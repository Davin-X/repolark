import RepolarkCore
import SwiftUI

struct MenuView: View {
    let account: Account
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            titleBar
            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.rlWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let snapshot = account.visible {
                let menu = RepolarkCore.Menu(snapshot)
                // A long list scrolls instead of running off the screen.
                if menu.inbox.count + min(account.changes.count, 4) > 6 {
                    ScrollView { VStack(alignment: .leading, spacing: 12) { content(snapshot, menu) } }
                        .frame(height: 440)
                } else {
                    content(snapshot, menu)
                }
            } else if account.isSignedIn {
                if account.isBusy { ProgressView("Reading GitHub…").frame(maxWidth: .infinity).padding() }
            } else {
                SignInView(account: account)
            }
            Divider()
            Button {
                // "Keep in Menu Bar" hid the Dock icon; bring it back first, or the window opens behind other apps.
                NSApp.setActivationPolicy(.regular)
                openWindow(id: "dashboard")
                // A menu bar app is not in front on its own.
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Text("Open Dashboard").frame(maxWidth: .infinity)
            }
            .keyboardShortcut("d")
            .buttonStyle(AccentButtonStyle())
        }
        .padding(12)
        .frame(width: 340)
        // Its own height, not the window's, so FitWindow sees when the two differ.
        .fixedSize(horizontal: false, vertical: true)
        .background(Color.rlBackground)
        .background(FitWindow())
        .tint(.rlAccent)
        .onAppear {
            account.checkLoginItem()
            account.refreshIfStale()
        }
    }

    /// Who you are on the left, the app's controls on the right, in every state.
    private var titleBar: some View {
        HStack(spacing: 8) {
            if let snapshot = account.visible {
                AsyncImage(url: snapshot.avatar) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                }
                .frame(width: 32, height: 32)
                .clipShape(.circle)
                .accessibilityHidden(true)
                VStack(alignment: .leading) {
                    Text("@\(snapshot.account)").font(.headline).lineLimit(1)
                    let updated = account.updated.map { " · \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
                    Text(RepolarkCore.Menu(snapshot).summary + updated).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            } else {
                Text("Repolark").font(.headline)
            }
            Spacer()
            if account.isSignedIn {
                iconButton("Refresh", "arrow.clockwise", key: "r") { Task { await account.refresh() } }
                    .disabled(account.isBusy)
            }
            iconButton("Settings", "gearshape", key: ",") {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            iconButton("Quit Repolark", "power", key: "q") {
                AppDelegate.quitCompletely = true
                NSApp.terminate(nil)
            }
        }
    }

    private func iconButton(_ label: String, _ symbol: String, key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 22).contentShape(.rect) }
            .buttonStyle(.borderless)
            .tint(.secondary)
            .foregroundStyle(.secondary)
            .keyboardShortcut(key)
            .help(label)
            .accessibilityLabel(label)
    }

    @ViewBuilder private func content(_ snapshot: Snapshot, _ menu: RepolarkCore.Menu) -> some View {
        if !snapshot.health.isEmpty {
            HealthBar(parts: snapshot.health).padding(10).card()
        }
        if !account.changes.isEmpty {
            SinceCard(changes: account.changes) { change in
                if let repo = snapshot.repos.first(where: { $0.id == change.repo }) { openURL(repo.url) }
            }
        }
        // Old data must not claim all is well.
        if menu.isAllClear && account.problem == nil {
            Label("Nothing needs you", systemImage: "checkmark.circle.fill").foregroundStyle(Color.rlGood)
        }
        section("Needs you", menu.needsYou)
        if menu.dependencyUpdates > 0 {
            VStack(alignment: .leading, spacing: 6) {
                header("Dependency updates")
                Link(destination: updatesPage(snapshot)) {
                    card(("shippingbox.fill", .secondary, "Dependency updates"), Text("^[\(menu.dependencyUpdates) update](inflect: true)"),
                         "\(menu.updatesReady) ready to merge · \(menu.stuckUpdates.count) failing")
                }
                .buttonStyle(.plain)
                ForEach(menu.stuckUpdates) { link($0) }
            }
        }
        section("Worth a look", menu.worthALook)
        Group {
            if !menu.running.isEmpty { Text("Checks running: \(menu.running.joined(separator: ", "))") }
            if menu.incomplete > 0 { Text("Could not read everything in ^[\(menu.incomplete) repo](inflect: true).") }
            if snapshot.inbox == nil { Text("Could not check review requests.") }
            if menu.unknownAlerts > 0 { Text("Alerts unavailable in ^[\(menu.unknownAlerts) repo](inflect: true).") }
        }
        .font(.caption).foregroundStyle(.secondary)
        if account.notificationsOff {
            Text("Notifications are off. Turn them on in System Settings.").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [Row]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                header(title)
                ForEach(rows) { link($0) }
            }
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func link(_ row: Row) -> some View {
        Link(destination: row.url) {
            card(row.look, Text(verbatim: row.title), row.note)
        }
        .buttonStyle(.plain)
        .help("\(row.note)\nRight-click to snooze or mute")
        .contextMenu {
            SnoozeMenu(account: account, row: row)
            if row.group == nil { Button("Mute \(row.repo)") { account.setMuted(row.repo, true) } }
        }
    }

    private func card(_ look: (symbol: String, color: Color, label: String), _ title: Text, _ note: String) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol: look.symbol, color: look.color)
                .accessibilityLabel(look.label)
            VStack(alignment: .leading) {
                title.fontWeight(.semibold)
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .padding(8)
        .card()
        .contentShape(.rect)
    }

    private func updatesPage(_ snapshot: Snapshot) -> URL {
        // Several user: terms mean any of them, so organization repositories are included.
        let owners = Set(snapshot.repos.compactMap { $0.id.split(separator: "/").first }).union([Substring(snapshot.account)])
        let anyOwner = owners.sorted().map { "user:\($0)" }.joined(separator: " ")
        var page = URLComponents(string: "https://github.com/pulls")!
        page.queryItems = [URLQueryItem(name: "q", value: "is:open is:pr \(anyOwner) author:app/dependabot author:app/renovate")]
        return page.url!
    }
}

/// MenuBarExtra keeps its window's height when the menu gets shorter, which leaves a see-through frame around it.
private struct FitWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.fit() }

    final class Probe: NSView {
        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            fit()
        }

        override func viewDidMoveToWindow() { fit() }

        func fit() {
            // Not during layout: resizing the window there would lay out again.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window, bounds.height > 0,
                      abs(window.contentLayoutRect.height - bounds.height) > 0.5 else { return }
                // The menu hangs from the menu bar, so the top edge stays put.
                let top = NSPoint(x: window.frame.minX, y: window.frame.maxY)
                window.setContentSize(NSSize(width: window.contentLayoutRect.width, height: bounds.height))
                window.setFrameTopLeftPoint(top)
            }
        }
    }
}

/// One look per kind of row, shared by the menu and the dashboard.
extension Row.Kind {
    var look: (symbol: String, color: Color, label: String) {
        switch self {
        case .broken: ("xmark.octagon.fill", .red, "Broken")
        case .warning: ("exclamationmark.triangle.fill", .rlWarning, "Warning")
        case .review: ("arrow.up.right.circle.fill", .secondary, "Review")
        case .pullRequest: ("arrow.triangle.pull", .secondary, "Pull request")
        }
    }
}

extension Row {
    var look: (symbol: String, color: Color, label: String) {
        var look = kind.look
        if isSecurity { (look.symbol, look.label) = ("exclamationmark.shield.fill", "Security alerts") }
        return look
    }
}

struct SnoozeMenu: View {
    let account: Account
    let row: Row

    var body: some View {
        // RepolarkCore has a Menu too.
        SwiftUI.Menu("Snooze") {
            Button("For a Day") { account.snooze(row, days: 1) }
            Button("For a Week") { account.snooze(row, days: 7) }
        }
        .fixedSize()
    }
}
