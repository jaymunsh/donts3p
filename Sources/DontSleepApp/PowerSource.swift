import Foundation
import IOKit.ps

enum PowerSourceState {
    case battery
    case AC
    case unavailable
}

protocol PowerSourceProviding {
    func powerSourceState() -> PowerSourceState
}

struct IOKitPowerSourceProvider: PowerSourceProviding {
    func powerSourceState() -> PowerSourceState {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return .unavailable }
        return Self.state(providingType: IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String?)
    }

    /// Desktops without a battery still report AC here, unlike the per-source list.
    static func state(providingType: String?) -> PowerSourceState {
        switch providingType {
        case kIOPMACPowerKey: .AC
        case kIOPMBatteryPowerKey, kIOPMUPSPowerKey: .battery
        default: .unavailable
        }
    }

    /// Charge of the internal battery, or nil when there is none.
    static func internalBatteryPercentage() -> Int? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return Int((Double(current) / Double(maximum) * 100).rounded())
        }
        return nil
    }
}
