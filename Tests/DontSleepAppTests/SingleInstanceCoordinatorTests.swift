import Foundation
import Testing
@testable import donts3p

struct SingleInstanceCoordinatorTests {
    @Test func testSecondNormalLaunchForwardsActivation() {
        let requester = Requester(reply: .enabled)
        let coordinator = SingleInstanceCoordinator(lock: Lock(acquires: false), requester: requester)
        #expect(coordinator.acquire(recovery: false) == .forwarded(.enabled))
        #expect(requester.called)
    }

    @Test func testSecondRecoveryLaunchDoesNotForward() {
        let requester = Requester(reply: .enabled)
        let coordinator = SingleInstanceCoordinator(lock: Lock(acquires: false), requester: requester)
        #expect(coordinator.acquire(recovery: true) == .recoveryLoser)
        #expect(!requester.called)
    }
    @Test func testExpiredDelayedHandlerDoesNotMutateState() {
        let home = shortTemporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }

        // Only the main-queue handler writes; read after the request has finished.
        nonisolated(unsafe) var handlerCalls = 0
        let listener = ActivationListener(homeDirectory: home, requestTimeout: 0.02) {
            handlerCalls += 1
            return .enabled
        }
        #expect(listener.start())
        defer { listener.stop() }

        DispatchQueue.main.async {
            Thread.sleep(forTimeInterval: 0.05)
        }
        let reply = UnixSocketActivationRequester(homeDirectory: home).enableAndActivate(timeout: 0.2)
        #expect(reply == nil)

        #expect(handlerCalls == 0)
    }

    @Test func testSocketReplyFramesRoundTripEveryVariant() {
        assertRoundTrip(.enabled)
        assertRoundTrip(.alreadyActive)
        assertRoundTrip(.failed(1))
        assertRoundTrip(.failed(-42))
    }

    private func assertRoundTrip(_ expected: ActivationReply) {
        let home = shortTemporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let listener = ActivationListener(homeDirectory: home) { expected }
        #expect(listener.start())
        defer { listener.stop() }

        #expect(UnixSocketActivationRequester(homeDirectory: home).enableAndActivate(timeout: 1) == expected)
    }
}

// sockaddr_un paths are limited to 104 bytes, which $TMPDIR-based homes exceed.
private func shortTemporaryHome() -> URL {
    URL(fileURLWithPath: "/tmp/d3p-\(UUID().uuidString.prefix(8))", isDirectory: true)
}

private final class Lock: InstanceLocking { let acquires: Bool; init(acquires: Bool) { self.acquires = acquires }; func acquire() -> Bool { acquires }; func release() {} }
private final class Requester: ActivationRequesting { let reply: ActivationReply?; var called = false; init(reply: ActivationReply?) { self.reply = reply }; func enableAndActivate(timeout: TimeInterval) -> ActivationReply? { called = true; return reply } }
