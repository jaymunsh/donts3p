import Foundation
import Testing
@testable import donts3p

struct SystemSleepOverrideTests {
    @Test func testParsesDistinctValuesForEachPowerProfile() throws {
        let snapshot = SystemSleepOverrideController.disablesleepSnapshot(in: """
        Battery Power:
         disablesleep 0
        AC Power:
         disablesleep 1
        UPS Power:
         disablesleep 0
        """)
        #expect(try snapshot == SystemSleepOverrideSnapshot(batteryPower: 0, acPower: 1, upsPower: 0))
    }

    @Test func testRejectsInvalidProfileValuesAndTreatsMissingKeyAsDefaultOff() throws {
        #expect(SystemSleepOverrideController.disablesleepSnapshot(in: "AC Power:\n disablesleep 2\n") == nil)
        #expect(SystemSleepOverrideController.disablesleepSnapshot(in: "AC Power:\n disablesleep 1 extra\n") == nil)
        #expect(SystemSleepOverrideController.disablesleepSnapshot(in: "sleep 0\n") == nil)
        #expect(try SystemSleepOverrideController.disablesleepSnapshot(in: "Battery Power:\n sleep 1\nAC Power:\n sleep 0\n") == SystemSleepOverrideSnapshot(batteryPower: 0, acPower: 0))
    }

    @Test func testEnableUsesFixedAllProfilesCommandAndPersistsSnapshot() throws {
        let prior = pmsetOutput(battery: 0, ac: 1, ups: 0)
        let enabled = pmsetOutput(battery: 1, ac: 1, ups: 1)
        let runner = Runner(outputs: [prior, prior, enabled])
        let store = Store()
        let controller = SystemSleepOverrideController(runner: runner, store: store, powerSourceProvider: Source(.AC))

        try controller.enable()

        #expect(try store.snapshot == SystemSleepOverrideSnapshot(batteryPower: 0, acPower: 1, upsPower: 0))
        #expect(controller.isEnabled)
        #expect(runner.calls.contains { $0.0 == "/usr/bin/osascript" && $0.1 == ["-e", "do shell script \"if /usr/bin/pmset -g batt | /usr/bin/grep -q 'AC Power'; then /usr/bin/pmset -a disablesleep 1; else exit 1; fi\" with administrator privileges"] })
    }

    @Test func testRestoreUsesExactPerProfileCommandAndRemovesSnapshotAfterVerification() throws {
        let prior = try SystemSleepOverrideSnapshot(batteryPower: 0, acPower: 1, upsPower: 0)
        let runner = Runner(outputs: [pmsetOutput(battery: 1, ac: 1, ups: 1), pmsetOutput(battery: 0, ac: 1, ups: 0)])
        let store = Store(snapshot: prior)
        let controller = SystemSleepOverrideController(runner: runner, store: store, powerSourceProvider: Source(.AC))

        try controller.restore()

        #expect(store.snapshot == nil)
        #expect(runner.calls.contains { $0.0 == "/usr/bin/osascript" && $0.1 == ["-e", "do shell script \"/usr/bin/pmset -b disablesleep 0; /usr/bin/pmset -c disablesleep 1; /usr/bin/pmset -u disablesleep 0\" with administrator privileges"] })
        #expect(!controller.hasPendingRestore)
        #expect(controller.observedState == .mixed)
    }

    @Test func testBatteryPowerDoesNotEnableOverride() {
        let runner = Runner(outputs: [pmsetOutput(battery: 0, ac: 0, ups: 0)])
        let controller = SystemSleepOverrideController(runner: runner, store: Store(), powerSourceProvider: Source(.battery))

        #expect(throws: SystemSleepOverrideError.notOnACPower) { try controller.enable() }
        #expect(!(runner.calls.contains { $0.0 == "/usr/bin/osascript" }))
    }

    @Test func testFailedRestoreVerificationKeepsSavedSnapshotForRecovery() throws {
        let prior = try SystemSleepOverrideSnapshot(batteryPower: 0, acPower: 1, upsPower: 0)
        let runner = Runner(outputs: [pmsetOutput(battery: 1, ac: 1, ups: 1), pmsetOutput(battery: 0, ac: 0, ups: 0)])
        let store = Store(snapshot: prior)
        let controller = SystemSleepOverrideController(runner: runner, store: store, powerSourceProvider: Source(.AC))

        #expect(throws: (any Error).self) { try controller.restore() }
        #expect(store.snapshot == prior)
    }

    @Test func testControllerRecreationRetainsRestoreOwnership() throws {
        let prior = try SystemSleepOverrideSnapshot(batteryPower: 0, acPower: 0, upsPower: 0)
        let store = Store(snapshot: prior)

        let controller = SystemSleepOverrideController(runner: Runner(outputs: [pmsetOutput(battery: 1, ac: 1, ups: 1)]), store: store, powerSourceProvider: Source(.AC))

        #expect(controller.hasPendingRestore)
        #expect(controller.observedState == .enabled)
    }

    @Test func testMixedStateIsObservedWithoutClaimingEnabled() {
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [pmsetOutput(battery: 1, ac: 0, ups: 1)]), store: Store(), powerSourceProvider: Source(.AC))

        #expect(controller.observedState == .mixed)
        #expect(!controller.isEnabled)
        #expect(!controller.hasPendingRestore)
    }

    @Test func testQueryFailureIsReportedAsUnknown() {
        let runner = Runner(outputs: [], statuses: [1])
        let controller = SystemSleepOverrideController(runner: runner, store: Store(), powerSourceProvider: Source(.AC))

        #expect(controller.observedState == .unknown)
        #expect(controller.diagnostic == SystemSleepOverrideError.commandFailed("").localizedDescription)
    }

    @Test func testExternalEnabledStateDoesNotCreateRestoreOwnership() {
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [pmsetOutput(battery: 1, ac: 1, ups: 1)]), store: Store(), powerSourceProvider: Source(.AC))

        #expect(controller.isEnabled)
        #expect(!controller.hasPendingRestore)
    }

    @Test func testACChangingBeforeMutationPreventsPrivilegedCommandAndKeepsSnapshot() {
        let store = Store()
        let runner = Runner(outputs: [pmsetOutput(battery: 0, ac: 0, ups: 0), pmsetOutput(battery: 0, ac: 0, ups: 0)])
        let source = Source([.AC, .battery])
        let controller = SystemSleepOverrideController(runner: runner, store: store, powerSourceProvider: source)

        #expect(throws: SystemSleepOverrideError.notOnACPower) { try controller.enable() }
        #expect(store.snapshot != nil)
        #expect(!(runner.calls.contains { $0.0 == "/usr/bin/osascript" }))
    }

    @Test func testUnreadableSnapshotBlocksEnableWithEmergencyInstructions() {
        let store = Store(readError: NSError(domain: "test", code: 1))
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [pmsetOutput(battery: 0, ac: 0, ups: 0)]), store: store, powerSourceProvider: Source(.AC))

        #expect(controller.diagnostic?.contains("Restore manually with: sudo /usr/bin/pmset -a disablesleep 0.") == true)
        let error = #expect(throws: (any Error).self) { try controller.enable() }
        #expect(error?.localizedDescription.contains("Restore manually with: sudo /usr/bin/pmset -a disablesleep 0.") == true)
    }

    @Test func testVerificationPreservesQueryFailure() throws {
        let prior = try SystemSleepOverrideSnapshot(batteryPower: 0, acPower: 0, upsPower: 0)
        let runner = Runner(outputs: [pmsetOutput(battery: 1, ac: 1, ups: 1), "verification failed"], statuses: [0, 1])
        let controller = SystemSleepOverrideController(runner: runner, store: Store(snapshot: prior), powerSourceProvider: Source(.AC))

        #expect(throws: SystemSleepOverrideError.commandFailed("verification failed")) { try controller.restore() }
    }

    @Test func testParsesGlobalSleepDisabledOnlyWhenUnambiguous() {
        #expect(SystemSleepOverrideController.globalSleepDisabled(in: " sleep 0\n SleepDisabled\t\t1\n") == 1)
        #expect(SystemSleepOverrideController.globalSleepDisabled(in: " sleep 0\n") == nil)
        #expect(SystemSleepOverrideController.globalSleepDisabled(in: " SleepDisabled 0\n SleepDisabled 1\n") == nil)
        #expect(SystemSleepOverrideController.globalSleepDisabled(in: " SleepDisabled 2\n") == nil)
    }

    @Test func testRestoreVerificationRejectsContradictingGlobalSleepDisabled() throws {
        let prior = try SystemSleepOverrideSnapshot(batteryPower: 0, acPower: 0, upsPower: 0)
        let store = Store(snapshot: prior)
        // Profiles no longer list disablesleep (parsed as 0) but the global line still says 1.
        let runner = Runner(outputs: [pmsetOutput(battery: 1, ac: 1, ups: 1), "Battery Power:\n sleep 1\nAC Power:\n sleep 0\nUPS Power:\n sleep 0\n"], globalOutput: " SleepDisabled 1\n")
        let controller = SystemSleepOverrideController(runner: runner, store: store, powerSourceProvider: Source(.AC))

        #expect(throws: (any Error).self) { try controller.restore() }
        #expect(store.snapshot == prior)
    }

    @Test func testGlobalSleepDisabledWithoutProfileValuesIsReported() {
        let controller = SystemSleepOverrideController(runner: Runner(outputs: ["AC Power:\n sleep 0\n"], globalOutput: " SleepDisabled 1\n"), store: Store(), powerSourceProvider: Source(.AC))
        #expect(controller.diagnostic?.contains("SleepDisabled 1") == true)
    }

    @Test func testDefaultStateIsOff() {
        let controller = SystemSleepOverrideController(runner: Runner(outputs: [pmsetOutput(battery: 0, ac: 0, ups: 0)]), store: Store(), powerSourceProvider: Source(.AC))
        #expect(!controller.isEnabled)
    }
}

private func pmsetOutput(battery: Int, ac: Int, ups: Int) -> String {
    """
    Battery Power:
     disablesleep \(battery)
    AC Power:
     disablesleep \(ac)
    UPS Power:
     disablesleep \(ups)
    """
}

private final class Runner: SystemCommandRunning {
    var outputs: [String]
    var statuses: [Int32]
    var calls: [(String, [String])] = []

    var globalOutput: String

    init(outputs: [String], statuses: [Int32] = [], globalOutput: String = "") {
        self.outputs = outputs
        self.statuses = statuses
        self.globalOutput = globalOutput
    }

    func run(executable: String, arguments: [String]) -> SystemCommandResult {
        calls.append((executable, arguments))
        if executable == "/usr/bin/pmset", arguments == ["-g"] {
            return SystemCommandResult(status: 0, output: globalOutput)
        }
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
