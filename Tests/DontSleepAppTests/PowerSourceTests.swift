import Foundation
import Testing
@testable import donts3p

struct PowerSourceTests {
    @Test func testProvidingPowerSourceTypeMapping() {
        #expect(IOKitPowerSourceProvider.state(providingType: "AC Power") == .AC)
        #expect(IOKitPowerSourceProvider.state(providingType: "Battery Power") == .battery)
        #expect(IOKitPowerSourceProvider.state(providingType: "UPS Power") == .battery)
        #expect(IOKitPowerSourceProvider.state(providingType: nil) == .unavailable)
    }
}
