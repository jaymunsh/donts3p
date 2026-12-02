import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let instance = SingleInstanceCoordinator()
    private var activationListener: ActivationListener?
    private var statusBarController: StatusBarController?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // NSApplication holds its delegate weakly.
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        let recovery = RecoveryManager.isRecoveryLaunch()
        switch instance.acquire(recovery: recovery) {
        case .owner:
            break
        case .forwarded, .recoveryLoser:
            exit(EXIT_SUCCESS)
        }

        let model = AppModel()
        let listener = ActivationListener {
            if model.desiredActive {
                model.handleWakeOrActivation()
                NSApp.activate(ignoringOtherApps: true)
                return .alreadyActive
            }
            model.enableAndActivate()
            NSApp.activate(ignoringOtherApps: true)
            return model.desiredActive ? .enabled : .failed(1)
        }
        guard listener.start() else { exit(EXIT_FAILURE) }
        activationListener = listener
        statusBarController = StatusBarController(model: model)
        model.launch(recovery: recovery)
    }
}
