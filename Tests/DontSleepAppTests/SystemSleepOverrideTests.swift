import Foundation
import Testing
@testable import donts3p

private let enableCommand = ["-e", "do shell script \"if /usr/bin/pmset -g batt | /usr/bin/grep -q 'AC Power'; then /usr/bin/pmset -a disablesleep 1; else exit 1; fi\" with administrator privileges"]

struct SystemSleepOverrideTests {
    @Test func testParsesGlobalSleepDisabledAsShownByPmset() {
        // pmset -g on macOS 27.2 before and after `pmset -a disablesleep 1`.
        #expect(SystemSleepOverrideController.sleepDisabled(in: "System-wide power settings:\nCurrently in use:\n sleep 0\n") == 0)
        #expect(SystemSleepOverrideController.sleepDisabled(in: "System-wide power settings:\n SleepDisabled\t\t1\nCurrently in use:\n sleep 0\n") == 1)
        #expect(SystemSleepOverrideController.sleepDisabled(in: " SleepDisabled 0\n") == 0)
        #expect(SystemSleepOverrideController.sleepDisabled(in: " SleepDisabled 2\n") == nil)
        #expect(SystemSleepOverrideController.sleepDisabled(in: " SleepDisabled 1 extra\n") == nil)
        #expect(SystemSleepOverrideController.sleepDisabled(in: " SleepDisabled 0\n SleepDisabled 1\n") == nil)
    }

    @Test func testReadsSnapshotsSavedByEarlierVersions() throws {
        let decode = { (json: String) throws -> SystemSleepOverrideSnapshot in try JSONDecoder().decode(SystemSleepOverrideSnapshot.self, from: Data(json.utf8)) }
        #expect(try decode(#"{"batteryPower":0,"acPower":0}"#) == SystemSleepOverrideSnapshot(sleepDisabled: 0))
        #expect(try decode(#"{"batteryPower":1,"acPower":1,"upsPower":1}"#) == SystemSleepOverrideSnapshot(sleepDisabled: 1))
        #expect(try decode(#"{"sleepDisabled":1}"#) == SystemSleepOverrideSnapshot(sleepDisabled: 1))
        #expect(throws: (any Error).self) { try decode(#"{"acPower":2}"#) }
        #expect(throws: (any Error).self) { try decode("{}") }
        let encoded = try String(decoding: JSONEncoder().encode(SystemSleepOverrideSnapshot(sleepDisabled: 0)), as: UTF8.self)
        #expect(encoded == #"{"sleepDisabled":0}"#)
    }

    @Test func testEnableUsesFixedCommandAndPersistsPriorValue() throws {
        let runner = Runner(outputs: [off, off, on])
        let store = Store()
        let controller = SystemSleepOverrideController(runner: runner, store: store, powerSourceProvider: Source(.AC))

        try controller.enable()

        #expect(try store.snapshot == SystemSleepOverrideSnapshot(sleepDisabled: 0))
        #expect(controller.isEnabled)
        #expect(controller.hasPendingRestore)
        #expect(runner.calls.contains { $0.0 == "/usr/bin/osascript" && $0.1 == enableCommand })
    }

    @Test func testFailedEnableVerificationKeepsSnapshotForRestore() throws {
        let store = Store()
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [off, off, off]), store: store, powerSourceProvider: Source(.AC))

        #expect(throws: (any Error).self) { try controller.enable() }
        #expect(try store.snapshot == SystemSleepOverrideSnapshot(sleepDisabled: 0))
    }

    @Test func testRestoreSetsPriorValueAndRemovesSnapshotAfterVerification() throws {
        let runner = Runner(outputs: [on, off])
        let store = Store(snapshot: try SystemSleepOverrideSnapshot(sleepDisabled: 0))
        let controller = SystemSleepOverrideController(runner: runner, store: store, powerSourceProvider: Source(.AC))

        try controller.restore()

        #expect(store.snapshot == nil)
        #expect(runner.calls.contains { $0.0 == "/usr/bin/osascript" && $0.1 == ["-e", "do shell script \"/usr/bin/pmset -a disablesleep 0\" with administrator privileges"] })
        #expect(!controller.hasPendingRestore)
        #expect(controller.observedState == .off)
    }

    @Test func testFailedRestoreVerificationKeepsSavedSnapshotForRecovery() throws {
        let prior = try SystemSleepOverrideSnapshot(sleepDisabled: 0)
        let store = Store(snapshot: prior)
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [on, on]), store: store, powerSourceProvider: Source(.AC))

        #expect(throws: (any Error).self) { try controller.restore() }
        #expect(store.snapshot == prior)
    }

    @Test func testBatteryPowerDoesNotEnableOverride() {
        let runner = Runner(outputs: [off])
        let controller = SystemSleepOverrideController(runner: runner, store: Store(), powerSourceProvider: Source(.battery))

        #expect(throws: SystemSleepOverrideError.notOnACPower) { try controller.enable() }
        #expect(!(runner.calls.contains { $0.0 == "/usr/bin/osascript" }))
    }

    @Test func testControllerRecreationRetainsRestoreOwnership() throws {
        let store = Store(snapshot: try SystemSleepOverrideSnapshot(sleepDisabled: 0))
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [on]), store: store, powerSourceProvider: Source(.AC))

        #expect(controller.hasPendingRestore)
        #expect(controller.observedState == .enabled)
    }

    @Test func testQueryFailureIsReportedAsUnknown() {
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [], statuses: [1]), store: Store(), powerSourceProvider: Source(.AC))

        #expect(controller.observedState == .unknown)
        #expect(controller.diagnostic == SystemSleepOverrideError.commandFailed("").localizedDescription)
    }

    @Test func testUnparseableOutputIsUnknown() {
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [" SleepDisabled 7\n"]), store: Store(), powerSourceProvider: Source(.AC))
        #expect(controller.observedState == .unknown)
        #expect(!controller.isEnabled)
    }

    @Test func testExternalEnabledStateDoesNotCreateRestoreOwnership() {
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [on]), store: Store(), powerSourceProvider: Source(.AC))

        #expect(controller.isEnabled)
        #expect(!controller.hasPendingRestore)
    }

    @Test func testACChangingBeforeMutationPreventsPrivilegedCommandAndKeepsSnapshot() {
        let store = Store()
        let runner = Runner(outputs: [off, off])
        let controller = SystemSleepOverrideController(runner: runner, store: store, powerSourceProvider: Source([.AC, .battery]))

        #expect(throws: SystemSleepOverrideError.notOnACPower) { try controller.enable() }
        #expect(store.snapshot != nil)
        #expect(!(runner.calls.contains { $0.0 == "/usr/bin/osascript" }))
    }

    @Test func testUnreadableSnapshotBlocksEnableWithEmergencyInstructions() {
        let store = Store(readError: NSError(domain: "test", code: 1))
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [off]), store: store, powerSourceProvider: Source(.AC))

        #expect(controller.diagnostic?.contains("Restore manually with: sudo /usr/bin/pmset -a disablesleep 0.") == true)
        let error = #expect(throws: (any Error).self) { try controller.enable() }
        #expect(error?.localizedDescription.contains("Restore manually with: sudo /usr/bin/pmset -a disablesleep 0.") == true)
    }

    @Test func testVerificationPreservesQueryFailure() throws {
        let runner = Runner(outputs: [on, "verification failed"], statuses: [0, 1])
        let controller = SystemSleepOverrideController(runner: runner, store: Store(snapshot: try SystemSleepOverrideSnapshot(sleepDisabled: 0)), powerSourceProvider: Source(.AC))

        #expect(throws: SystemSleepOverrideError.commandFailed("verification failed")) { try controller.restore() }
    }

    @Test func testDefaultStateIsOff() {
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [off]), store: Store(), powerSourceProvider: Source(.AC))
        #expect(!controller.isEnabled)
        #expect(controller.observedState == .off)
    }
}

private let off = "System-wide power settings:\nCurrently in use:\n sleep 0\n"
private let on = "System-wide power settings:\n SleepDisabled\t\t1\nCurrently in use:\n sleep 0\n"

private final class Runner: SystemCommandRunning {
    var outputs: [String]
    var statuses: [Int32]
    var calls: [(String, [String])] = []

    init(outputs: [String], statuses: [Int32] = []) {
        self.outputs = outputs
        self.statuses = statuses
    }

    func run(executable: String, arguments: [String]) -> SystemCommandResult {
        calls.append((executable, arguments))
        if executable == "/usr/bin/pmset" {
            let status = statuses.isEmpty ? 0 : statuses.removeFirst()
            return SystemCommandResult(status: status, output: outputs.isEmpty ? "" : outputs.removeFirst())
        }
        return SystemCommandResult(status: 0, output: "")
    }
}

private final class Store: SystemSleepOverrideStoring {
    var snapshot: SystemSleepOverrideSnapshot?
    let readError: Error?

    init(snapshot: SystemSleepOverrideSnapshot? = nil, readError: Error? = nil) {
        self.snapshot = snapshot
        self.readError = readError
    }

    func savedSnapshot() throws -> SystemSleepOverrideSnapshot? {
        if let readError { throw readError }
        return snapshot
    }
    func saveSnapshot(_ snapshot: SystemSleepOverrideSnapshot) throws { self.snapshot = snapshot }
    func removeSavedSnapshot() throws { snapshot = nil }
}

private final class Source: PowerSourceProviding {
    var states: [PowerSourceState]
    init(_ state: PowerSourceState) { states = [state] }
    init(_ states: [PowerSourceState]) { self.states = states }
    func powerSourceState() -> PowerSourceState { states.count > 1 ? states.removeFirst() : (states.first ?? .battery) }
}
