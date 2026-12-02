import Darwin
import Foundation
import Security
import ServiceManagement
import DontSleepShared

protocol RecoveryManaging {
    func enableRecovery() throws
    func disableRecovery() throws
    func repairRegistration()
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
    /// Code identity of the program launchd spawns for the agent (nil when unknown).
    private let currentBuild: String?
    private let service: SMAppService
    private let legacyService: SMAppService
    private let fileManager: FileManager
    private let isAgentRunning: () -> Bool
    private let now: () -> Date
    private var lastRegistration: Date?

    init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
         fileManager: FileManager = .default,
         service: SMAppService = .agent(plistName: "org.donts3p.recovery.plist"),
         legacyService: SMAppService = .agent(plistName: "org.dontsleep.recovery.plist"),
         currentBuild: String? = RecoveryManager.codeIdentity(of: Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/Helpers/donts3pRecoveryLauncher")),
         isAgentRunning: @escaping () -> Bool = { RecoveryManager.isProcessRunning(at: Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/Helpers/donts3pRecoverySupervisor")) },
         now: @escaping () -> Date = Date.init) {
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
        self.isAgentRunning = isAgentRunning
        self.now = now
    }

    var status: LoginRecoveryStatus {
        switch service.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .off
        }
    }

    func enableRecovery() throws {
        try enableRecovery(force: false)
    }

    private func enableRecovery(force: Bool) throws {
        try deactivateLegacyRecovery()
        let markerExisted = fileManager.fileExists(atPath: markerURL.path)
        try writeMarker()

        do {
            if service.status == .enabled {
                // A running supervisor already watches an existing marker; re-registering
                // would only churn the Background Task Management record. But launchd pins
                // the job to the code identity seen at register time, so a replaced binary
                // fails with EX_CONFIG until the agent is registered again.
                if !force && markerExisted && isRegisteredBuildCurrent { return }
                // Without a marker the supervisor has exited; re-register to start it again.
                try service.unregister()
                guard service.status != .enabled else {
                    throw RecoveryManagerError.serviceNotEnabled(rollbackError: nil)
                }
            }
            lastRegistration = now()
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

    static let repairInterval: TimeInterval = 120

    /// Keeps the agent registered for this build and running. launchd only spawns
    /// the launcher whose cdhash it recorded, and register() reuses an existing
    /// Background Task Management item together with that old record. When the
    /// spawn is refused, BTM drops the item and recreates it for the launcher on
    /// disk, but only a later register() picks it up, so an agent that should be
    /// running and is not gets registered again.
    func repairRegistration() {
        guard service.status == .enabled, fileManager.fileExists(atPath: markerURL.path) else { return }
        let elapsed = lastRegistration.map { now().timeIntervalSince($0) }
        guard Self.needsRegistration(buildCurrent: isRegisteredBuildCurrent, agentRunning: isAgentRunning(),
                                     sinceLastRegistration: elapsed) else { return }
        try? enableRecovery(force: true)
    }

    /// A healthy agent is left alone; a stopped one is re-registered at most once per
    /// repairInterval, which gives BTM time to recreate a refused item.
    static func needsRegistration(buildCurrent: Bool, agentRunning: Bool, sinceLastRegistration: TimeInterval?) -> Bool {
        if !buildCurrent { return true }
        if agentRunning { return false }
        return (sinceLastRegistration ?? .infinity) >= repairInterval
    }

    static func isProcessRunning(at url: URL) -> Bool {
        let target = url.resolvingSymlinksInPath().path
        var pids = [pid_t](repeating: 0, count: 4096)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return false }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        for pid in pids.prefix(Int(count)) where pid > 0 {
            if proc_pidpath(pid, &path, UInt32(path.count)) > 0, String(cString: path) == target { return true }
        }
        return false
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
