import RepolarkCore
import SwiftUI

private let dockClicked = Notification.Name("dockClicked")

private final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "")?.apply()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { NotificationCenter.default.post(name: dockClicked, object: nil) }
        return true
    }
}

@main struct RepolarkApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    // Not @State: the app is created once, and the Command Line Tools cannot expand that macro.
    private let account = Account(demo: CommandLine.arguments.contains("--demo"))

    private let dashboard = Dashboard()

    var body: some Scene {
        MenuBarExtra {
            MenuView(account: account)
        } label: {
            MenuBarLabel(account: account)
        }
        .menuBarExtraStyle(.window)
        // After the menu bar item, so it does not open by itself at launch.
        Window("Repolark", id: "dashboard") {
            DashboardView(account: account, dashboard: dashboard)
        }
        .defaultSize(width: 1080, height: 700)
        Settings {
            SettingsView(account: account)
        }
    }
}

private struct MenuBarLabel: View {
    let account: Account
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let badge = account.visible.map { RepolarkCore.Menu($0).badge } ?? 0
        Image(nsImage: birdIcon(singing: badge > 0)).accessibilityLabel("Repolark, \(badge) need you")
            // The menu bar icon is the one view that always exists, so it opens the window for the Dock.
            .onReceive(NotificationCenter.default.publisher(for: dockClicked)) { _ in
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
            }
        if badge > 0 { Text("\(badge)") }
    }
}
