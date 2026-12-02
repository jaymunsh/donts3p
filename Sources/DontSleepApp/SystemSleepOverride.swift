import Foundation

/// The prior value of the global `disablesleep` setting (`SleepDisabled` in `pmset -g`).
/// `pmset -a disablesleep` changes one system-wide value; per-profile flags have no
/// separate value and `pmset -g custom` never lists it (observed on macOS 27.2).
struct SystemSleepOverrideSnapshot: Codable, Equatable {
    let sleepDisabled: Int

    init(sleepDisabled: Int) throws {
        guard sleepDisabled == 0 || sleepDisabled == 1 else { throw SystemSleepOverrideError.priorValueUnavailable }
        self.sleepDisabled = sleepDisabled
    }

    private enum CodingKeys: String, CodingKey {
        case sleepDisabled
        // Written by 1.1.1 and earlier, which assumed per-profile values.
        case batteryPower, acPower, upsPower
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try container.decodeIfPresent(Int.self, forKey: .sleepDisabled) {
            try self.init(sleepDisabled: value)
            return
        }
        let legacy = try [CodingKeys.batteryPower, .acPower, .upsPower].compactMap { try container.decodeIfPresent(Int.self, forKey: $0) }
        guard !legacy.isEmpty, legacy.allSatisfy({ $0 == 0 || $0 == 1 }) else { throw SystemSleepOverrideError.priorValueUnavailable }
        try self.init(sleepDisabled: legacy.contains(1) ? 1 : 0)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sleepDisabled, forKey: .sleepDisabled)
    }
}

enum SystemSleepOverrideObservedState: Equatable {
    case off
    case enabled
    case unknown
}

enum SystemSleepOverrideError: LocalizedError, Equatable {
    case notOnACPower
    case priorValueUnavailable
    case verificationFailed(expected: SystemSleepOverrideSnapshot, actual: SystemSleepOverrideSnapshot?)
    case commandFailed(String)
    case persistenceFailed(String)

    var errorDescription: String? {
        switch self {
        case .notOnACPower: return "System sleep override can only be enabled while connected to AC power."
        case .priorValueUnavailable: return "Unable to read the current system sleep setting."
        case let .verificationFailed(expected, actual): return "System sleep override verification failed: expected SleepDisabled \(expected.sleepDisabled), found \(actual.map { String($0.sleepDisabled) } ?? "no value")."
        case let .commandFailed(message): return "The administrator command failed: \(message)"
        case let .persistenceFailed(message): return "Unable to save the prior system sleep setting: \(message)"
        }
    }
}

struct SystemCommandResult {
    let status: Int32
    let output: String
}

protocol SystemCommandRunning {
    func run(executable: String, arguments: [String]) -> SystemCommandResult
}

struct ProcessSystemCommandRunner: SystemCommandRunning {
    func run(executable: String, arguments: [String]) -> SystemCommandResult {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        do {
            try process.run()
            // Drain the pipe before waiting, or output larger than the pipe buffer deadlocks.
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return SystemCommandResult(status: process.terminationStatus, output: String(data: data, encoding: .utf8) ?? "")
        } catch {
            return SystemCommandResult(status: -1, output: error.localizedDescription)
        }
    }
}

protocol SystemSleepOverrideStoring: AnyObject {
    func savedSnapshot() throws -> SystemSleepOverrideSnapshot?
    func saveSnapshot(_ snapshot: SystemSleepOverrideSnapshot) throws
    func removeSavedSnapshot() throws
}

final class ApplicationSupportSystemSleepOverrideStore: SystemSleepOverrideStoring {
    private let fileManager: FileManager
    private let fileURL: URL

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        fileURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/org.donts3p", isDirectory: true)
            .appendingPathComponent("system-sleep-override.json")
    }

    func savedSnapshot() throws -> SystemSleepOverrideSnapshot? {
        guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
        return try JSONDecoder().decode(SystemSleepOverrideSnapshot.self, from: Data(contentsOf: fileURL))
    }

    func saveSnapshot(_ snapshot: SystemSleepOverrideSnapshot) throws {
        try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic)
    }

    func removeSavedSnapshot() throws {
        guard fileManager.fileExists(atPath: fileURL.path) else { return }
        try fileManager.removeItem(at: fileURL)
    }
}

protocol SystemSleepOverrideControlling: AnyObject {
    var isEnabled: Bool { get }
    var observedState: SystemSleepOverrideObservedState { get }
    var hasPendingRestore: Bool { get }
    var diagnostic: String? { get }
    func refresh()
    func enable() throws
    func restore() throws
}

final class SystemSleepOverrideController: SystemSleepOverrideControlling {
    private let runner: SystemCommandRunning
    private let store: SystemSleepOverrideStoring
    private let powerSourceProvider: PowerSourceProviding
    private(set) var isEnabled = false
    private(set) var observedState: SystemSleepOverrideObservedState = .unknown
    private(set) var hasPendingRestore = false
    private(set) var diagnostic: String?
    private var snapshotReadError: Error?

    init(runner: SystemCommandRunning = ProcessSystemCommandRunner(), store: SystemSleepOverrideStoring = ApplicationSupportSystemSleepOverrideStore(), powerSourceProvider: PowerSourceProviding = IOKitPowerSourceProvider()) {
        self.runner = runner
        self.store = store
        self.powerSourceProvider = powerSourceProvider
        refresh()
    }

    /// Parses the `SleepDisabled` line of `pmset -g`. pmset omits the line while the
    /// setting is at its default, so a missing line means 0; a malformed or repeated
    /// line means the format is not understood.
    static func sleepDisabled(in output: String) -> Int? {
        var values: [Int] = []
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.first == "SleepDisabled" else { continue }
            guard fields.count == 2, let value = Int(fields[1]), value == 0 || value == 1 else { return nil }
            values.append(value)
        }
        return values.count <= 1 ? (values.first ?? 0) : nil
    }

    func refresh() {
        do {
            hasPendingRestore = try store.savedSnapshot() != nil
            snapshotReadError = nil
        } catch {
            hasPendingRestore = false
            snapshotReadError = error
        }

        do {
            observedState = try readSnapshot().sleepDisabled == 1 ? .enabled : .off
            diagnostic = nil
        } catch {
            observedState = .unknown
            diagnostic = error.localizedDescription
        }
        isEnabled = observedState == .enabled

        if let snapshotReadError {
            diagnostic = "Saved recovery snapshot is unreadable. Do not enable the override. Restore manually with: sudo /usr/bin/pmset -a disablesleep 0. (\(snapshotReadError.localizedDescription))"
        }
    }

    func enable() throws {
        guard snapshotReadError == nil else {
            throw SystemSleepOverrideError.persistenceFailed("Saved recovery snapshot is unreadable. Restore manually with: sudo /usr/bin/pmset -a disablesleep 0.")
        }
        guard powerSourceProvider.powerSourceState() == .AC else { throw SystemSleepOverrideError.notOnACPower }
        let prior = try readSnapshot()
        guard try store.savedSnapshot() == nil else { throw SystemSleepOverrideError.commandFailed("A previous override must be restored before enabling again.") }
        do { try store.saveSnapshot(prior) } catch { throw SystemSleepOverrideError.persistenceFailed(error.localizedDescription) }
        hasPendingRestore = true
        guard powerSourceProvider.powerSourceState() == .AC else { throw SystemSleepOverrideError.notOnACPower }
        try runPrivileged(command: "if /usr/bin/pmset -g batt | /usr/bin/grep -q 'AC Power'; then /usr/bin/pmset -a disablesleep 1; else exit 1; fi")
        try verify(SystemSleepOverrideSnapshot(sleepDisabled: 1))
        observedState = .enabled
        isEnabled = true
        diagnostic = nil
    }

    func restore() throws {
        guard let prior = try store.savedSnapshot() else { throw SystemSleepOverrideError.priorValueUnavailable }
        try runPrivileged(command: "/usr/bin/pmset -a disablesleep \(prior.sleepDisabled)")
        try verify(prior)
        do { try store.removeSavedSnapshot() } catch { throw SystemSleepOverrideError.persistenceFailed(error.localizedDescription) }
        hasPendingRestore = false
        observedState = prior.sleepDisabled == 1 ? .enabled : .off
        isEnabled = observedState == .enabled
        diagnostic = nil
    }

    private func readSnapshot() throws -> SystemSleepOverrideSnapshot {
        let result = runner.run(executable: "/usr/bin/pmset", arguments: ["-g"])
        guard result.status == 0 else { throw SystemSleepOverrideError.commandFailed(result.output) }
        guard let value = Self.sleepDisabled(in: result.output) else { throw SystemSleepOverrideError.priorValueUnavailable }
        return try SystemSleepOverrideSnapshot(sleepDisabled: value)
    }

    private func runPrivileged(command: String) throws {
        let script = "do shell script \"\(command)\" with administrator privileges"
        let result = runner.run(executable: "/usr/bin/osascript", arguments: ["-e", script])
        guard result.status == 0 else { throw SystemSleepOverrideError.commandFailed(result.output) }
    }

    private func verify(_ expected: SystemSleepOverrideSnapshot) throws {
        let actual = try readSnapshot()
        guard actual == expected else { throw SystemSleepOverrideError.verificationFailed(expected: expected, actual: actual) }
    }
}
