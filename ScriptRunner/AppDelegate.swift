import AppKit
import UserNotifications

class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppAppearance.apply(.current())
        configureNotifications()
        showMainWindowOnLaunch()
        startAutoStartScripts()
    }

    func applicationWillTerminate(_ notification: Notification) {
        SchedulerService.shared.stop()
        ScriptManager.shared.terminateAllScriptsForAppExit()
    }

    private func configureNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // Without this, crash and schedule notifications are silently dropped.
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            guard let error else { return }
            print("Notification authorization failed: \(error.localizedDescription)")
        }
    }

    private func showMainWindowOnLaunch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            WindowManager.shared.openMainWindow(
                tab: .scripts,
                scriptManager: ScriptManager.shared
            )
        }
    }

    private func startAutoStartScripts() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            ScriptManager.shared.startAutoStartScripts()
            // After auto-start so an auto-started script owed a catch-up run isn't launched twice.
            SchedulerService.shared.start(manager: ScriptManager.shared)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
