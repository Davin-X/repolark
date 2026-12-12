import RepolarkCore
import SwiftUI

private let dockClicked = Notification.Name("dockClicked")

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "")?.apply()
        // The bar shows the columns' own grey and no divider, so it meets them cleanly. Set on the window, not with
        // SwiftUI's toolbarBackground, which stops double-clicks on the bar from reaching macOS.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("dashboard") == true {
                    window.titlebarSeparatorStyle = .none
                    window.titlebarAppearsTransparent = true
                }
            }
        }
        // Under the transparent bar the columns take the clicks; hand a double-click there back to the
        // title bar, which runs the user's own setting (Fill, Zoom or Minimize).
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            let handled = MainActor.assumeIsolated {
                guard event.clickCount == 2, let window = event.window, window.titlebarAppearsTransparent,
                      event.locationInWindow.y > window.contentLayoutRect.maxY,
                      let content = window.contentView, let frame = content.superview,
                      frame.hitTest(event.locationInWindow)?.isDescendant(of: content) == true else { return false }
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "None": break
                case "Minimize": window.miniaturize(nil)
                case "Fill":
                    // Fill takes the whole visible screen; a second double-click puts it back.
                    guard let screen = window.screen?.visibleFrame else { break }
                    if window.frame == screen, let old = AppDelegate.unfilled { window.setFrame(old, display: true, animate: true) }
                    else { AppDelegate.unfilled = window.frame; window.setFrame(screen, display: true, animate: true) }
                default: window.zoom(nil)
                }
                return true
            }
            return handled ? nil : event
        }
    }

    /// Set by the menu's own Quit button, which always quits.
    @MainActor static var quitCompletely = false
    /// The dashboard's frame before a double-click filled the screen.
    @MainActor static var unfilled: NSRect?

    /// Quit from the Dock or ⌘Q asks whether to keep watching from the menu bar.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Log out, restart and shut down send a reason; never hold those up.
        let isSystem = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: kAEQuitReason) != nil
        if Self.quitCompletely || isSystem { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit Repolark?"
        alert.informativeText = "Keep it in the menu bar to still hear when something breaks."
        alert.addButton(withTitle: "Keep in Menu Bar")
        alert.addButton(withTitle: "Quit Completely")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateNow }
        NSApp.windows.filter { $0.isVisible && $0.level == .normal }.forEach { $0.close() }
        NSApp.setActivationPolicy(.accessory)
        return .terminateCancel
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Clicking the menu bar bird also activates the app and can land here; only a real reopen event (Dock, Finder) opens the dashboard.
        let isReopenEvent = NSAppleEventManager.shared().currentAppleEvent?.eventID == kAEReopenApplication
        guard isReopenEvent else { return true }
        // The menu's own panel can count as visible, so bring the Dock icon back here, not only when we open the window.
        NSApp.setActivationPolicy(.regular)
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
            MenuView(account: account, dashboard: dashboard)
        } label: {
            MenuBarLabel(account: account)
        }
        .menuBarExtraStyle(.window)
        // After the menu bar item, so it does not open by itself at launch.
        Window("Repolark", id: "dashboard") {
            DashboardView(account: account, dashboard: dashboard)
        }
        .defaultSize(width: 1100, height: 700)
        // Keeps the tall bar now that the dashboard hides the stock title.
        .windowToolbarStyle(.unified)
        .commands {
            // refresh() ignores a second press and a signed-out one by itself.
            CommandGroup(after: .toolbar) {
                Button("Search") {
                    dashboard.searchRequests += 1
                }
                .keyboardShortcut("f")
                Button("Refresh") { Task { await account.refresh() } }.keyboardShortcut("r")
            }
            // The only way to switch tabs while the sidebar is hidden.
            CommandMenu("Go") {
                ForEach(Array(RepoFilter.allCases.enumerated()), id: \.offset) { index, filter in
                    Button(DashboardView.title(filter)) { dashboard.filter = filter }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }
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
                NSApp.setActivationPolicy(.regular)
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
            }
        if badge > 0 { Text("\(badge)") }
    }
}
