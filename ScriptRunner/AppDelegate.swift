import AppKit
import UserNotifications

class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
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
        // Without this the authorization status stays `.notDetermined`, and every
        // crash or scheduled-run notification is silently dropped before delivery.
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
            // Started after auto-start so a script that is both auto-started and
            // owed a catch-up run is already running, and the overlap policy
            // decides what happens rather than launching it twice.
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
