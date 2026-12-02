import Foundation
import Testing
@testable import donts3p

struct PowerSourceMonitorTests {
    @Test func testProvidingPowerSourceTypeMapping() {
        #expect(IOKitPowerSourceProvider.state(providingType: "AC Power") == .AC)
        #expect(IOKitPowerSourceProvider.state(providingType: "Battery Power") == .battery)
        #expect(IOKitPowerSourceProvider.state(providingType: "UPS Power") == .battery)
        #expect(IOKitPowerSourceProvider.state(providingType: nil) == .unavailable)
    }

    @Test func testBatteryWarningIsDeduplicatedAndACResetsIt() {
        let source = Source(onBattery: true)
        let store = WarningStore()
        let monitor = PowerSourceMonitor(provider: source, store: store, bootID: "boot")
        #expect(monitor.sample())
        #expect(!monitor.sample())
        source.state = .AC
        #expect(!monitor.sample())
        source.state = .battery
        #expect(monitor.sample())
    }
    @Test func testUnavailablePowerSourcePreservesBatteryWarningLatch() {
        let source = Source(state: .battery)
        let store = WarningStore()
        let monitor = PowerSourceMonitor(provider: source, store: store, bootID: "boot")

        #expect(monitor.sample())
        source.state = .unavailable
        #expect(!monitor.sample())
        source.state = .battery
        #expect(!monitor.sample())
    }

    @Test func testSameBootSessionDeduplicatesAcrossRelaunches() {
        let store = WarningStore()
        #expect(PowerSourceMonitor(provider: Source(onBattery: true), store: store, bootID: "stable-boot").sample())
        #expect(!(PowerSourceMonitor(provider: Source(onBattery: true), store: store, bootID: "stable-boot").sample()))
        #expect(PowerSourceMonitor(provider: Source(onBattery: true), store: store, bootID: "new-boot").sample())
    }
    @Test func testMissingBootIDDoesNotPersistDeduplication() {
        let source = Source(onBattery: true)
        let store = WarningStore()
        let monitor = PowerSourceMonitor(provider: source, store: store, bootSessionIdentifier: MissingBootID())
        #expect(monitor.bootIDUnavailable)
        #expect(monitor.sample())
        #expect(monitor.sample())
        #expect(store.values.isEmpty)
    }

}
private final class Source: PowerSourceProviding {
    var state: PowerSourceState
    init(onBattery: Bool) { state = onBattery ? .battery : .AC }
    init(state: PowerSourceState) { self.state = state }
    func powerSourceState() -> PowerSourceState { state }
}
private final class WarningStore: BatteryWarningStoring {
    var values: [String: Bool] = [:]
    func warnedOnBattery(bootID: String) -> Bool { values[bootID] ?? false }
    func setWarnedOnBattery(_ warned: Bool, bootID: String) { values[bootID] = warned }
}
private final class MissingBootID: BootSessionIdentifying {
    func bootSessionID() -> String? { nil }
}
