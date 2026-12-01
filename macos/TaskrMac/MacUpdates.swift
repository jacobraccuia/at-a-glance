import Sparkle

/// Once a night, while Taskr is open. The feed lives on the same server as the account.
final class MacUpdates: NSObject {
    static let shared = MacUpdates()
    private var controller: SPUStandardUpdaterController?

    func start() {
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller.updater.automaticallyChecksForUpdates = true
        controller.updater.automaticallyDownloadsUpdates = true
        controller.updater.updateCheckInterval = 60 * 60 * 24
        self.controller = controller
    }

    @objc func check() {
        controller?.checkForUpdates(nil)
    }
}
