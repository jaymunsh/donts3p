import Foundation
import AppKit
import DontSleepShared

protocol RecoveryLaunching {
    func launchRecovery() throws
}

enum RecoveryLaunchError: Error {
    case applicationMissing
    case completionTimedOut
    case launchRejected(Error)
}

protocol RecoveryApplicationOpening {
    func openApplication(at url: URL, arguments: [String], completion: @escaping @Sendable (Error?) -> Void)
}

struct LaunchServicesApplicationOpener: RecoveryApplicationOpening {
    func openApplication(at url: URL, arguments: [String], completion: @escaping @Sendable (Error?) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            completion(error)
        }
    }
}

struct LaunchServicesRecoveryLauncher: RecoveryLaunching {
    static let completionTimeout: DispatchTimeInterval = .seconds(10)

    let applicationURL: URL
    let opener: RecoveryApplicationOpening
    let timeout: DispatchTimeInterval

    init(
        applicationURL: URL = LaunchServicesRecoveryLauncher.containingApplicationURL() ?? LaunchAgentContract.applicationURL,
        opener: RecoveryApplicationOpening = LaunchServicesApplicationOpener(),
        timeout: DispatchTimeInterval = LaunchServicesRecoveryLauncher.completionTimeout
    ) {
        self.applicationURL = applicationURL
        self.opener = opener
        self.timeout = timeout
    }

    /// The supervisor ships at donts3p.app/Contents/Library/Helpers, so the app
    /// it recovers is the bundle four path components above its executable.
    static func containingApplicationURL(executableURL: URL? = Bundle.main.executableURL) -> URL? {
        guard let executableURL else { return nil }
        var url = executableURL.resolvingSymlinksInPath()
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url.pathExtension == "app" ? url : nil
    }

    func launchRecovery() throws {
        guard FileManager.default.fileExists(atPath: applicationURL.path) else {
            throw RecoveryLaunchError.applicationMissing
        }
        let semaphore = DispatchSemaphore(value: 0)
        // Written once before the semaphore signal and read only after it.
        nonisolated(unsafe) var launchError: Error?
        opener.openApplication(at: applicationURL, arguments: [LaunchAgentContract.recoveryArgument]) { error in
            launchError = error
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            throw RecoveryLaunchError.completionTimedOut
        }
        if let launchError {
            throw RecoveryLaunchError.launchRejected(launchError)
        }
    }
}
