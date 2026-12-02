import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let instance = SingleInstanceCoordinator()
    private var activationListener: ActivationListener?
    private var statusBarController: StatusBarController?
    private var model: AppModel?
    private var isShowingAlreadyRunningAlert = false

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
        self.model = model
        let listener = ActivationListener { [weak self] in
            let reply: ActivationReply
            if model.desiredActive {
                model.handleWakeOrActivation()
                reply = .alreadyActive
            } else {
                model.enableAndActivate()
                reply = model.desiredActive ? .enabled : .failed(1)
            }
            // Reply first; the alert runs modally on a later main-loop turn.
            DispatchQueue.main.async { self?.showAlreadyRunningAlert(model: model) }
            return reply
        }
        guard listener.start() else { exit(EXIT_FAILURE) }
        activationListener = listener
        statusBarController = StatusBarController(model: model)
        model.launch(recovery: recovery)
    }

    /// Launch Services reopens a running app in place (Finder, Spotlight, `open`)
    /// instead of starting a second instance, so the socket path never sees it.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let model {
            if !model.desiredActive { model.enableAndActivate() } else { model.handleWakeOrActivation() }
            // Let the reopen Apple event return before the alert runs modally.
            DispatchQueue.main.async { self.showAlreadyRunningAlert(model: model) }
        }
        return false
    }

    /// Opening the app again is the only way back in when its menu-bar icon is
    /// hidden (macOS 26+ lets users turn off menu bar items per app).
    private func showAlreadyRunningAlert(model: AppModel) {
        guard !isShowingAlreadyRunningAlert else { return }
        isShowingAlreadyRunningAlert = true
        defer { isShowingAlreadyRunningAlert = false }
        let alert = NSAlert()
        alert.messageText = "donts3p is running"
        alert.informativeText = "Sleep prevention is \(model.isProtected ? "active" : "inactive"). Use the Z³ icon in the menu bar. If you can't see it, it may be hidden: on macOS 26 or later, allow donts3p under System Settings → Menu Bar."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open System Settings")
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        }
    }
}
