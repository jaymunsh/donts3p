import Foundation
import Darwin
import DontSleepShared

protocol RecoveryAttemptScheduling {
    func wait(seconds: TimeInterval)
}

struct SystemRecoveryAttemptScheduler: RecoveryAttemptScheduling {
    func wait(seconds: TimeInterval) {
        Thread.sleep(forTimeInterval: seconds)
    }
}

enum SupervisorResult: Equatable {
    case success
    case failure
}
private enum RecoveryState {
    case recovering
    case handoff(remaining: TimeInterval)
    case awaitingLeaseExpiry
    case degraded
}

private struct DegradedRecoveryState: Codable {
    let lastLaunchFailureType: String
    let lastLaunchFailureTimestamp: String
    let attemptCount: Int
    let bootID: String
    let machContinuousTicks: UInt64
}


struct RecoverySupervisor {
    static let retryDelays: [TimeInterval] = [1, 5, 30]
    static let monitorInterval: TimeInterval = 1
    static let launchServicesBudget: TimeInterval = 10
    static let handoffBudget: TimeInterval = 10
    static let leaseBudgetSeconds: TimeInterval = retryDelays.reduce(0, +)
        + (Double(retryDelays.count + 1) * launchServicesBudget)
        + handoffBudget

    let intentStore: IntentMarkerStore
    let livenessMonitor: AppLivenessMonitoring
    let leaseStore: RecoveryLaunchLeaseStore
    let launcher: RecoveryLaunching
    let scheduler: RecoveryAttemptScheduling
    let fileSystem: SupervisorFileSystem
    let degradedStateURL: URL
    let leaseDurationTicks: UInt64

    init(
        homeDirectory: URL,
        fileSystem: SupervisorFileSystem = LocalSupervisorFileSystem(),
        clock: RecoveryClock = SystemRecoveryClock(),
        bootIdentifier: BootIdentifying = SystemBootIdentifier(),
        launcher: RecoveryLaunching = LaunchServicesRecoveryLauncher(),
        scheduler: RecoveryAttemptScheduling = SystemRecoveryAttemptScheduler(),
        leaseDurationTicks: UInt64 = RecoverySupervisor.defaultLeaseDurationTicks()
    ) {
        self.intentStore = IntentMarkerStore(homeDirectory: homeDirectory, fileSystem: fileSystem)
        self.livenessMonitor = AppLivenessMonitor(homeDirectory: homeDirectory, fileSystem: fileSystem)
        self.leaseStore = RecoveryLaunchLeaseStore(homeDirectory: homeDirectory, fileSystem: fileSystem, clock: clock, bootIdentifier: bootIdentifier)
        self.launcher = launcher
        self.scheduler = scheduler
        self.fileSystem = fileSystem
        self.degradedStateURL = LaunchAgentContract.recoveryDegradedURL(homeDirectory: homeDirectory)
        self.leaseDurationTicks = leaseDurationTicks
    }

    init(intentStore: IntentMarkerStore, livenessMonitor: AppLivenessMonitoring, leaseStore: RecoveryLaunchLeaseStore, launcher: RecoveryLaunching, scheduler: RecoveryAttemptScheduling, fileSystem: SupervisorFileSystem, degradedStateURL: URL, leaseDurationTicks: UInt64) {
        self.intentStore = intentStore
        self.livenessMonitor = livenessMonitor
        self.leaseStore = leaseStore
        self.launcher = launcher
        self.scheduler = scheduler
        self.fileSystem = fileSystem
        self.degradedStateURL = degradedStateURL
        self.leaseDurationTicks = leaseDurationTicks
    }

    func run() -> SupervisorResult {
        var ownedLease: RecoveryLaunchLease?
        var recoveryState: RecoveryState = degradedStateIsFromCurrentBoot() ? .degraded : .recovering

        do {
            // The loop never returns to a run loop, so each pass drains its own
            // autorelease pool; otherwise Foundation reads accumulate forever.
            while try autoreleasepool(invoking: { try step(&ownedLease, &recoveryState) }) {}
            return .success
        } catch {
            return .failure
        }
    }

    /// One monitoring pass. Returns false once recovery intent is gone.
    private func step(_ ownedLease: inout RecoveryLaunchLease?, _ recoveryState: inout RecoveryState) throws -> Bool {
        guard try intentStore.recoveryIsEnabled() else { return false }
        if livenessMonitor.appIsAlive() {
            if let lease = ownedLease {
                try leaseStore.clear(lease)
                ownedLease = nil
            }
            clearDegradedState()
            recoveryState = .recovering
            if !livenessMonitor.waitForAppExit() {
                scheduler.wait(seconds: Self.monitorInterval)
            }
            return true
        }

        if case .awaitingLeaseExpiry = recoveryState {
            if try leaseStore.activeLease() != nil {
                scheduler.wait(seconds: Self.monitorInterval)
                return true
            }
            ownedLease = nil
            recoveryState = .recovering
            return true
        }

        if case .degraded = recoveryState {
            scheduler.wait(seconds: Self.monitorInterval)
            return true
        }

        if ownedLease == nil {
            ownedLease = try leaseStore.acquire(validForTicks: leaseDurationTicks)
        }
        guard var lease = ownedLease else {
            scheduler.wait(seconds: Self.monitorInterval)
            return true
        }

        if case .handoff(let remaining) = recoveryState {
            lease = try leaseStore.renew(lease, validForTicks: leaseDurationTicks)
            ownedLease = lease
            recoveryState = remaining > Self.monitorInterval
                ? .handoff(remaining: remaining - Self.monitorInterval)
                : .awaitingLeaseExpiry
            scheduler.wait(seconds: Self.monitorInterval)
            return true
        }

        var lastLaunchFailure: Error?
        var launched = false
        for attempt in 0...Self.retryDelays.count {
            if attempt > 0 { scheduler.wait(seconds: Self.retryDelays[attempt - 1]) }
            lease = try leaseStore.renew(lease, validForTicks: leaseDurationTicks)
            ownedLease = lease
            do {
                try launcher.launchRecovery()
                launched = true
                break
            } catch {
                lastLaunchFailure = error
            }
        }

        if launched {
            recoveryState = .handoff(remaining: Self.handoffBudget)
        } else {
            try persistDegradedState(lastLaunchFailure, attemptCount: Self.retryDelays.count + 1)
            recoveryState = .degraded
        }

        scheduler.wait(seconds: Self.monitorInterval)
        return true
    }

    /// A degraded record only suppresses recovery for the boot that produced it;
    /// otherwise one failed login launch would disable recovery permanently.
    private func degradedStateIsFromCurrentBoot() -> Bool {
        guard fileSystem.fileExists(at: degradedStateURL) else { return false }
        if let data = try? fileSystem.readData(at: degradedStateURL),
           let state = try? JSONDecoder().decode(DegradedRecoveryState.self, from: data),
           let bootID = try? leaseStore.bootIdentifier.bootIdentifier(),
           state.bootID == bootID {
            return true
        }
        clearDegradedState()
        return false
    }

    private func clearDegradedState() {
        try? fileSystem.removeItem(at: degradedStateURL)
    }

    private func persistDegradedState(_ error: Error?, attemptCount: Int) throws {
        let failureType = error.map { String(reflecting: type(of: $0)).prefix(256) } ?? "unknown"
        let state = DegradedRecoveryState(
            lastLaunchFailureType: String(failureType),
            lastLaunchFailureTimestamp: ISO8601DateFormatter().string(from: Date()),
            attemptCount: attemptCount,
            bootID: try leaseStore.bootIdentifier.bootIdentifier(),
            machContinuousTicks: leaseStore.clock.continuousTimeTicks()
        )
        try fileSystem.writeAtomically(try JSONEncoder().encode(state), to: degradedStateURL)
    }

    static func defaultLeaseDurationTicks() -> UInt64 {
        let budgetSeconds = leaseBudgetSeconds
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.numer != 0 else {
            return UInt64(budgetSeconds * 1_000_000_000)
        }
        return (UInt64(budgetSeconds * 1_000_000_000) * UInt64(timebase.denom)) / UInt64(timebase.numer)
    }
}

let supervisor = RecoverySupervisor(homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
exit(supervisor.run() == .success ? EXIT_SUCCESS : EXIT_FAILURE)
