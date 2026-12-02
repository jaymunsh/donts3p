import Foundation
import Testing
@testable import donts3p

struct RecoveryManagerTests {
    @Test func codeIdentityIsTheSignedCodeHash() {
        let hash = RecoveryManager.codeIdentity(of: URL(fileURLWithPath: "/bin/ls"))
        #expect(hash?.count == 40)
        #expect(hash == RecoveryManager.codeIdentity(of: URL(fileURLWithPath: "/bin/ls")))
        #expect(hash != RecoveryManager.codeIdentity(of: URL(fileURLWithPath: "/bin/cat")))
        #expect(RecoveryManager.codeIdentity(of: URL(fileURLWithPath: "/nonexistent")) == nil)
    }

    @Test func registersAgainOnlyWhenTheBuildChangedOrTheAgentStopped() {
        #expect(RecoveryManager.needsRegistration(buildCurrent: false, agentRunning: true, sinceLastRegistration: 1))
        #expect(!RecoveryManager.needsRegistration(buildCurrent: true, agentRunning: true, sinceLastRegistration: nil))
        #expect(RecoveryManager.needsRegistration(buildCurrent: true, agentRunning: false, sinceLastRegistration: nil))
        #expect(!RecoveryManager.needsRegistration(buildCurrent: true, agentRunning: false, sinceLastRegistration: 30))
        #expect(RecoveryManager.needsRegistration(buildCurrent: true, agentRunning: false, sinceLastRegistration: 120))
    }

    @Test func findsRunningProcessesByExecutablePath() {
        #expect(RecoveryManager.isProcessRunning(at: URL(fileURLWithPath: "/sbin/launchd")))
        #expect(!RecoveryManager.isProcessRunning(at: URL(fileURLWithPath: "/nonexistent/donts3pRecoverySupervisor")))
    }
}
