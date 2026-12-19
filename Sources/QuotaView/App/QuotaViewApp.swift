import AppKit
import SwiftUI

@main
@MainActor
struct NotchGaugeApp: App {
    @NSApplicationDelegateAdaptor(NotchGaugeAppDelegate.self)
    private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(
                store: appDelegate.store,
                preferences: appDelegate.preferences,
                activityRuntime: appDelegate.activityRuntime,
                updateController: appDelegate.updateController,
                menuBarController: appDelegate.menuBarController
            )
            .environment(\.locale, appDelegate.preferences.locale)
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class NotchGaugeAppDelegate: NSObject, NSApplicationDelegate {
    let store: CodexStatusStore
    let preferences: AppPreferences
    let activityRuntime: CodexActivityRuntime
    let updateController: AppUpdateController

    private var settingsWindowController: NotchGaugeSettingsWindowController?
    fileprivate lazy var menuBarController = IslandMenuBarController(preferences: preferences)
    private var isPreparingTermination = false

    override init() {
        AstaSansFontRegistrar.registerBundledFonts()
        let preferences = AppPreferences()
        if Bundle.main.bundleIdentifier == "com.quotaview.development073",
           UserDefaults.standard.object(forKey: "development073.initialized") == nil {
            preferences.codexActivityIslandEnabled = true
            UserDefaults.standard.set(true, forKey: "development073.initialized")
        }
        let statusStore = CodexStatusStore(preferences: preferences)
        self.preferences = preferences
        self.store = statusStore
        self.activityRuntime = CodexActivityRuntime(
            preferences: preferences,
            quotaStatusStore: statusStore
        )
        self.updateController = AppUpdateController()
        super.init()
    }

    func applicationDidFinishLaunching(
        _ notification: Notification
    ) {
        // The controller admits only the official, trusted Release identity.
        // Debug and isolated development builds remain inactive.
        updateController.start()
        let settings = NotchGaugeSettingsWindowController(
            store: store,
            preferences: preferences,
            activityRuntime: activityRuntime,
            updateController: updateController,
            menuBarController: menuBarController
        )
        settingsWindowController = settings
        NotificationCenter.default.addObserver(self, selector: #selector(showClaudeIntegration(_:)),
                                               name: .openAgentIntegrationSettings, object: nil)
        let board = activityRuntime.liveIsland.board.state
        board.onSceneChange = { [weak self] scene in self?.preferences.selectScene(scene) }
        IslandAttentionController.shared.start(board: board)
        activityRuntime.onOpenSettings = { [weak settings] in settings?.openSettings() }
        if #available(macOS 27.0, *) {
            activityRuntime.liveIsland.board.bindMenuBar(menuBarController)
            menuBarController.checkOnLaunch()
        }
        store.start()
        activityRuntime.start()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            BrandAnnouncementController.shared.presentOnLaunch(copy: self.preferences.copy)
        }
    }

    @objc private func showClaudeIntegration(_ notification: Notification) {
        SettingsLink.shared.requestedAgent = .claudeCode
        settingsWindowController?.openSettings()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindowController?.openSettings()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        false
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard !isPreparingTermination else {
            return .terminateLater
        }

        isPreparingTermination = true
        IslandAttentionController.shared.stop()
        Task {
            async let stopStatus: Void = store.stop()
            async let stopActivity: Void = activityRuntime.stop()
            _ = await (stopStatus, stopActivity)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
