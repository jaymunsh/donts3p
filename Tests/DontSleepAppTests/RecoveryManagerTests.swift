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
}
