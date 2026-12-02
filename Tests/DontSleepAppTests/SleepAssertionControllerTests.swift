import AppKit
import IOKit.pwr_mgt
import Foundation
import Testing
@testable import donts3p
import DontSleepShared

struct SleepAssertionControllerTests {
    @Test func testActiveSampleIsFreshAtZeroAge() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let observation = AssertionObservation(state: .active, sampledAt: now)

        #expect(observation.isFreshActive(now: now))
    }

    @Test func testActiveSampleIsFreshAtExactMaximumAge() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let observation = AssertionObservation(state: .active, sampledAt: now.addingTimeInterval(-35))

        #expect(observation.isFreshActive(now: now, maximumAge: 35))
    }

    @Test func testActiveSampleIsInactiveJustPastMaximumAge() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let observation = AssertionObservation(state: .active, sampledAt: now.addingTimeInterval(-35.001))

        #expect(!(observation.isFreshActive(now: now, maximumAge: 35)))
    }

    @Test func testFutureDatedActiveSampleIsInactive() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let observation = AssertionObservation(state: .active, sampledAt: now.addingTimeInterval(1))

        #expect(!(observation.isFreshActive(now: now)))
    }

    @Test func testActiveSampleIsInactiveWithNegativeMaximumAge() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let observation = AssertionObservation(state: .active, sampledAt: now)

        #expect(!(observation.isFreshActive(now: now, maximumAge: -1)))
    }

    @Test func testReleaseFailureLeavesPendingObservation() {
        let provider = AssertionProvider(active: true, releaseFails: true)
        let controller = SleepAssertionController(provider: provider)
        controller.enable()
        #expect(!controller.release())
        #expect(controller.observation.state == .failed("off-release-pending"))
    }
    @Test func testEnableRecreatesAnAssertionThatIsNoLongerObserved() {
        let provider = VanishingAssertionProvider()
        let controller = SleepAssertionController(provider: provider)
        controller.enable()
        #expect(controller.assertionID == 1)
        provider.active.remove(1)

        controller.enable()

        #expect(provider.released == [1])
        #expect(controller.assertionID == 2)
        #expect(controller.observation.state == .active)
    }

    @Test func testStatusIconMapsFreshActiveObservationToCheckmark() {
        let now = Date()
        let state = Donts3pStatusIconState(observation: AssertionObservation(state: .active, sampledAt: now), now: now)

        #expect(state == .active)
        #expect(state.accessibilityLabel == "donts3p: sleep prevention active")
    }

    @Test func testStatusIconMapsStaleAndFailedObservationsToX() {
        let now = Date()
        let stale = Donts3pStatusIconState(observation: AssertionObservation(state: .active, sampledAt: now.addingTimeInterval(-36)), now: now)
        let failed = Donts3pStatusIconState(observation: AssertionObservation(state: .failed("create"), sampledAt: now), now: now)

        #expect(stale == .inactive)
        #expect(failed.accessibilityLabel == "donts3p: sleep prevention inactive")
    }
    @Test func testDonts3pLaunchAgentContractUsesFixedCurrentAndLegacyPaths() {
        let home = URL(fileURLWithPath: "/tmp/donts3p-test-home")
        #expect(LaunchAgentContract.appBundleIdentifier == "org.donts3p")
        #expect(LaunchAgentContract.recoveryLabel == "org.donts3p.recovery")
        #expect(LaunchAgentContract.applicationURL.path == "/Applications/donts3p.app")
        #expect(LaunchAgentContract.stateDirectory(homeDirectory: home).path == "/tmp/donts3p-test-home/Library/Application Support/org.donts3p")
        #expect(LaunchAgentContract.legacyRecoveryLabel == "org.dontsleep.recovery")
    }
}

private final class AssertionProvider: SleepAssertionProviding {
    let active: Bool
    let releaseFails: Bool
    init(active: Bool, releaseFails: Bool = false) { self.active = active; self.releaseFails = releaseFails }
    func create() throws -> IOPMAssertionID { 42 }
    func release(_ id: IOPMAssertionID) throws { if releaseFails { throw TestError.failed } }
    func isOwnedAssertionActive(_ id: IOPMAssertionID) throws -> Bool { active }
    enum TestError: Error { case failed }
}

private final class VanishingAssertionProvider: SleepAssertionProviding {
    var next: IOPMAssertionID = 1
    var active: Set<IOPMAssertionID> = []
    var released: [IOPMAssertionID] = []
    func create() throws -> IOPMAssertionID { defer { next += 1 }; active.insert(next); return next }
    func release(_ id: IOPMAssertionID) throws { released.append(id); active.remove(id) }
    func isOwnedAssertionActive(_ id: IOPMAssertionID) throws -> Bool { active.contains(id) }
}

@MainActor
struct StatusIconRenderingTests {
    @Test func testIconsRenderAtRetinaScale() throws {
        for state in [Donts3pStatusIconState.active, .inactive] {
            let image = compactStatusIcon(state: state)
            let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 44, pixelsHigh: 36, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = image.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image.draw(in: NSRect(origin: .zero, size: image.size))
            NSGraphicsContext.restoreGraphicsState()
            if let path = ProcessInfo.processInfo.environment["DONTS3P_ICON_DUMP"] {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(path)-\(state).png"))
            }
            let drawn = (0..<44).contains { x in (0..<36).contains { y in (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 } }
            #expect(image.isTemplate)
            #expect(drawn)
        }
    }
}
