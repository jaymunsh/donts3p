import IOKit.pwr_mgt
import Foundation
import Testing
@testable import donts3p
import DontSleepShared

@MainActor
struct AppModelTests {
    @Test func testRecoveryLaunchHonorsDurableIntentWithoutReconciliation() {
        let intent = Intent(stored: true)
        let recovery = Recovery()
        let model = makeModel(intent: intent, recovery: recovery)
        model.launch(recovery: true)
        #expect(model.desiredActive)
        #expect(model.isProtected)
        #expect(recovery.events.events == ["recovery:refresh"])
    }

    @Test func testFirstNormalLaunchEnablesIntentAndRecoveryBeforeAssertion() {
        let events = EventLog()
        let intent = Intent(stored: nil, events: events)
        let recovery = Recovery(events: events)
        let model = makeModel(intent: intent, recovery: recovery, events: events)
        model.launch(recovery: false)
        #expect(model.desiredActive)
        #expect(events.events == ["intent:true", "recovery:enable", "create"])
    }
    @Test func testNormalLaunchWithStoredFalsePerformsFullEnable() {
        let events = EventLog()
        let intent = Intent(stored: false, events: events)
        let model = makeModel(intent: intent, recovery: Recovery(events: events), events: events)

        model.launch(recovery: false)

        #expect(model.desiredActive)
        #expect(events.events == ["intent:true", "recovery:enable", "create"])
    }

    @Test func testFalseRecoveryLaunchTerminatesWithoutMutationOrLifecycle() {
        let events = EventLog()
        let terminator = Terminator(events: events)
        let model = makeModel(intent: Intent(stored: false, events: events), recovery: Recovery(events: events), terminator: terminator, events: events)

        model.launch(recovery: true)

        #expect(events.events == ["terminate"])
        #expect(!model.desiredActive)
    }

    @Test func testRegistrationFailureStillCreatesAssertion() {
        let events = EventLog()
        let intent = Intent(stored: false, events: events)
        let model = makeModel(intent: intent, recovery: Recovery(enableError: Failure.failed, events: events), events: events)
        model.enableAndActivate()
        #expect(model.desiredActive)
        #expect(model.isProtected)
        #expect(events.events == ["intent:true", "recovery:enable", "create"])
        #expect(model.terminalOffDiagnostic != nil)
    }

    @Test func testPendingLoginItemApprovalStillCreatesAssertionWithoutDiagnostic() {
        let events = EventLog()
        let model = makeModel(intent: Intent(stored: false, events: events), recovery: Recovery(enableError: RecoveryManagerError.requiresApproval, events: events), events: events)
        model.enableAndActivate()
        #expect(model.isProtected)
        #expect(events.events == ["intent:true", "recovery:enable", "create"])
        #expect(model.terminalOffDiagnostic == nil)
    }

    @Test func testOffPersistsFalseBeforeRecoveryRemovalAndRelease() {
        let events = EventLog()
        let intent = Intent(stored: true, events: events)
        let model = makeModel(intent: intent, recovery: Recovery(events: events), events: events)
        model.launch(recovery: true)
        events.events.removeAll()
        model.disable()
        #expect(events.events == ["intent:false", "recovery:disable", "release"])
    }
    @Test func testOffReleasesAssertionWhenRecoveryUnregisterFails() {
        let events = EventLog()
        let recovery = Recovery(disableError: Failure.failed, events: events)
        let model = makeModel(intent: Intent(stored: true, events: events), recovery: recovery, events: events)
        model.launch(recovery: true)
        events.events.removeAll()

        model.disable()

        #expect(events.events == ["intent:false", "recovery:disable", "release"])
        #expect(model.terminalOffDiagnostic == "Unable to disable recovery: failed")
    }
    @Test func testReleaseClassifiesOnlyAfterInitialAttemptAndThreeRetries() {
        let events = EventLog()
        let model = AppModel(
            controller: SleepAssertionController(provider: FlakyAssertionProvider(events: events, failures: 4)),
            intentStore: Intent(stored: true, events: events),
            recoveryManager: Recovery(events: events),
            systemSleepOverrideController: NoOverride(),
            terminator: Terminator(events: events)
        )
        model.launch(recovery: true)
        events.events.removeAll()

        model.disable()
        model.retryPendingRelease()
        model.retryPendingRelease()
        model.retryPendingRelease()

        #expect(events.events == [
            "intent:false", "recovery:disable",
            "release", "release", "release", "release", "terminate",
        ])
        #expect(model.terminalOffDiagnostic == "Unable to release sleep assertion after retries; quitting to let process teardown release it.")
    }

    @Test func testQuitCleansUpBeforeTermination() {
        let events = EventLog()
        let terminator = Terminator(events: events)
        let model = makeModel(intent: Intent(stored: true, events: events), recovery: Recovery(events: events), terminator: terminator, events: events)
        model.launch(recovery: true)
        events.events.removeAll()
        model.quit()
        #expect(events.events == ["intent:false", "recovery:disable", "release", "terminate"])
    }
    @Test func testQuitTerminatesAfterPendingReleaseEventuallySucceeds() {
        let events = EventLog()
        let provider = FlakyAssertionProvider(events: events, failures: 1)
        let model = AppModel(
            controller: SleepAssertionController(provider: provider),
            intentStore: Intent(stored: true, events: events),
            recoveryManager: Recovery(events: events),
            systemSleepOverrideController: NoOverride(),
            terminator: Terminator(events: events)
        )
        model.launch(recovery: true)
        events.events.removeAll()
        model.quit()
        #expect(events.events == ["intent:false", "recovery:disable", "release"])
        model.retryPendingRelease()
        #expect(events.events == ["intent:false", "recovery:disable", "release", "release", "terminate"])
    }

    @Test func testLabsActionRunsOffMainThreadAndReportsFailure() async throws {
        let override = FailingOverride()
        let model = AppModel(
            controller: SleepAssertionController(provider: AssertionProvider(events: EventLog())),
            intentStore: Intent(stored: true),
            recoveryManager: Recovery(),
            systemSleepOverrideController: override,
            terminator: Terminator()
        )

        model.confirmSystemSleepOverrideEnable()
        for _ in 0..<200 where model.systemSleepOverrideDiagnostic == nil {
            try await Task.sleep(for: .milliseconds(5))
        }

        #expect(model.systemSleepOverrideDiagnostic == "denied")
        #expect(override.ranOnMainThread == false)
    }

    private func makeModel(intent: Intent, recovery: Recovery, terminator: Terminator = Terminator(), events: EventLog = EventLog()) -> AppModel {
        AppModel(controller: SleepAssertionController(provider: AssertionProvider(events: events)), intentStore: intent, recoveryManager: recovery, systemSleepOverrideController: NoOverride(), terminator: terminator)
    }
}

private enum Failure: Error { case failed }
private final class EventLog { var events: [String] = [] }
private final class Intent: IntentStoring {
    var stored: Bool?
    let events: EventLog?
    init(stored: Bool?, events: EventLog? = nil) { self.stored = stored; self.events = events }
    func desiredActive() throws -> Bool { stored ?? false }
    func storedDesiredActive() throws -> Bool? { stored }
    func setDesiredActive(_ active: Bool) throws { stored = active; events?.events.append("intent:\(active)") }
}
private final class Recovery: RecoveryManaging {
    let enableError: Error?
    let disableError: Error?
    let events: EventLog
    init(enableError: Error? = nil, disableError: Error? = nil, events: EventLog = EventLog()) {
        self.enableError = enableError
        self.disableError = disableError
        self.events = events
    }
    func enableRecovery() throws { events.events.append("recovery:enable"); if let enableError { throw enableError } }
    func disableRecovery() throws { events.events.append("recovery:disable"); if let disableError { throw disableError } }
    func reregisterIfBuildChanged() { events.events.append("recovery:refresh") }
    var status: LoginRecoveryStatus { .enabled }
}
/// Keeps AppModel tests from running the real pmset on the main thread.
private final class NoOverride: SystemSleepOverrideControlling {
    let isEnabled = false
    let observedState = SystemSleepOverrideObservedState.off
    let hasPendingRestore = false
    let diagnostic: String? = nil
    func refresh() {}
    func enable() throws {}
    func restore() throws {}
}
private final class FailingOverride: SystemSleepOverrideControlling, @unchecked Sendable {
    let isEnabled = false
    let observedState = SystemSleepOverrideObservedState.off
    let hasPendingRestore = false
    let diagnostic: String? = nil
    var ranOnMainThread: Bool?
    func refresh() {}
    func enable() throws {
        ranOnMainThread = Thread.isMainThread
        throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "denied"])
    }
    func restore() throws {}
}
private final class Terminator: ProcessTerminating { let events: EventLog?; init(events: EventLog? = nil) { self.events = events }; func terminate() { events?.events.append("terminate") } }
private final class AssertionProvider: SleepAssertionProviding {
    let events: EventLog; init(events: EventLog) { self.events = events }
    func create() throws -> IOPMAssertionID { events.events.append("create"); return 1 }
    func release(_ id: IOPMAssertionID) throws { events.events.append("release") }
    func isOwnedAssertionActive(_ id: IOPMAssertionID) throws -> Bool { true }
}
private final class FlakyAssertionProvider: SleepAssertionProviding {
    let events: EventLog
    var failures: Int
    var active = true

    init(events: EventLog, failures: Int) {
        self.events = events
        self.failures = failures
    }

    func create() throws -> IOPMAssertionID { events.events.append("create"); return 1 }

    func release(_ id: IOPMAssertionID) throws {
        events.events.append("release")
        if failures > 0 {
            failures -= 1
            throw Failure.failed
        }
        active = false
    }

    func isOwnedAssertionActive(_ id: IOPMAssertionID) throws -> Bool { active }
}
