import Darwin
import Foundation
import Security
import ServiceManagement
import DontSleepShared

protocol RecoveryManaging {
    func enableRecovery() throws
    func disableRecovery() throws
    func reregisterIfBuildChanged()
    var status: LoginRecoveryStatus { get }
}

enum LoginRecoveryStatus: Equatable {
    case enabled
    case requiresApproval
    case off
}

enum RecoveryManagerError: Error {
    case serviceNotEnabled(rollbackError: Error?)
    /// The marker is kept so recovery starts as soon as the user approves the item.
    case requiresApproval
    /// Service registration failed; the marker was rolled back (rollbackError if that failed too).
    case registrationFailed(primary: Error, rollbackError: Error?)
}

/// Owns the unprivileged launch-agent and marker transaction. The marker is
/// durably published before launchd can start the recovery supervisor.
final class RecoveryManager: RecoveryManaging {
    private let markerURL: URL
    private let degradedStateURL: URL
    private let legacyMarkerURL: URL
    private let buildStampURL: URL
    /// Code identity of the supervisor this app would register (nil when unknown).
    private let currentBuild: String?
    private let service: SMAppService
    private let legacyService: SMAppService
    private let fileManager: FileManager

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
         fileManager: FileManager = .default,
         service: SMAppService = .agent(plistName: "org.donts3p.recovery.plist"),
         legacyService: SMAppService = .agent(plistName: "org.dontsleep.recovery.plist"),
         currentBuild: String? = RecoveryManager.codeIdentity(of: Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/Helpers/donts3pRecoverySupervisor"))) {
        self.markerURL = LaunchAgentContract.intentMarkerURL(homeDirectory: homeDirectory)
        self.degradedStateURL = LaunchAgentContract.recoveryDegradedURL(homeDirectory: homeDirectory)
        self.legacyMarkerURL = homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(LaunchAgentContract.legacyStateDirectoryName, isDirectory: true)
            .appendingPathComponent("recovery.enabled")
        self.buildStampURL = LaunchAgentContract.recoveryBuildStampURL(homeDirectory: homeDirectory)
        self.currentBuild = currentBuild
        self.fileManager = fileManager
        self.service = service
        self.legacyService = legacyService
    }

    var status: LoginRecoveryStatus {
        switch service.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .off
        }
    }

    func enableRecovery() throws {
        try deactivateLegacyRecovery()
        let markerExisted = fileManager.fileExists(atPath: markerURL.path)
        try writeMarker()

        do {
            if service.status == .enabled {
                // A running supervisor already watches an existing marker; re-registering
                // would only churn the Background Task Management record. But launchd pins
                // the job to the code identity seen at register time, so a replaced binary
                // fails with EX_CONFIG until the agent is registered again.
                if markerExisted && isRegisteredBuildCurrent { return }
                // Without a marker the supervisor has exited; re-register to start it again.
                try service.unregister()
                guard service.status != .enabled else {
                    throw RecoveryManagerError.serviceNotEnabled(rollbackError: nil)
                }
            }
            try service.register()
            guard service.status == .enabled else {
                throw RecoveryManagerError.serviceNotEnabled(rollbackError: nil)
            }
            writeBuildStamp()
        } catch {
            if service.status == .requiresApproval {
                // The registration exists for this build and starts once approved.
                writeBuildStamp()
                throw RecoveryManagerError.requiresApproval
            }
            let primary = error
            do {
                try fileManager.removeItem(at: markerURL)
                throw RecoveryManagerError.registrationFailed(primary: primary, rollbackError: nil)
            } catch let error as RecoveryManagerError {
                throw error
            } catch {
                throw RecoveryManagerError.registrationFailed(primary: primary, rollbackError: error)
            }
        }
    }

    /// A recovery launch may come from a supervisor whose binary was replaced on disk;
    /// its next spawn would fail with EX_CONFIG, so move the registration to this build.
    func reregisterIfBuildChanged() {
        guard service.status == .enabled, !isRegisteredBuildCurrent,
              fileManager.fileExists(atPath: markerURL.path) else { return }
        try? enableRecovery()
    }

    private func writeBuildStamp() {
        guard let currentBuild else { return }
        try? Data(currentBuild.utf8).write(to: buildStampURL, options: .atomic)
    }

    private var isRegisteredBuildCurrent: Bool {
        guard let currentBuild else { return true }
        return (try? String(contentsOf: buildStampURL, encoding: .utf8)) == currentBuild
    }

    /// The cdhash launchd records for the job; it changes with every ad-hoc build.
    static func codeIdentity(of url: URL) -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, [], &info) == errSecSuccess,
              let hash = (info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data else { return nil }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    private func writeMarker() throws {
        let directory = markerURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)

        let temporaryURL = directory.appendingPathComponent(".\(markerURL.lastPathComponent).\(UUID().uuidString)")
        let descriptor = open(temporaryURL.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer {
            _ = close(descriptor)
            try? fileManager.removeItem(at: temporaryURL)
        }

        let data = Array("enabled\n".utf8)
        var offset = 0
        while offset < data.count {
            let written = data.withUnsafeBytes { write(descriptor, $0.baseAddress!.advanced(by: offset), data.count - offset) }
            guard written > 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            offset += written
        }
        guard fsync(descriptor) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        guard rename(temporaryURL.path, markerURL.path) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }

        let directoryDescriptor = open(directory.path, O_RDONLY)
        guard directoryDescriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { _ = close(directoryDescriptor) }
        guard fsync(directoryDescriptor) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }
    private func deactivateLegacyRecovery() throws {
        if legacyService.status == .enabled {
            try legacyService.unregister()
            guard legacyService.status != .enabled else {
                throw RecoveryManagerError.serviceNotEnabled(rollbackError: nil)
            }
        }
        if fileManager.fileExists(atPath: legacyMarkerURL.path) {
            try fileManager.removeItem(at: legacyMarkerURL)
        }
    }


    func disableRecovery() throws {
        // Do not touch the supervisor lease: an active supervisor owns it and will
        // observe the marker removal before releasing it.
        if fileManager.fileExists(atPath: markerURL.path) {
            try fileManager.removeItem(at: markerURL)
        }
        if service.status == .enabled || service.status == .requiresApproval {
            try service.unregister()
        }
        try? fileManager.removeItem(at: buildStampURL)
        if fileManager.fileExists(atPath: degradedStateURL.path) {
            try fileManager.removeItem(at: degradedStateURL)
        }
        try deactivateLegacyRecovery()
    }

    static func isRecoveryLaunch(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains(LaunchAgentContract.recoveryArgument)
    }
}
