import RepolarkCore
import SwiftUI

struct MenuView: View {
    let account: Account
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.rlWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let snapshot = account.visible {
                let menu = RepolarkCore.Menu(snapshot)
                // A long list scrolls instead of running off the screen.
                if menu.inbox.count > 6 {
                    ScrollView { VStack(alignment: .leading, spacing: 12) { content(snapshot, menu) } }
                        .frame(height: 440)
                } else {
                    content(snapshot, menu)
                }
            } else if let code = account.code {
                signingIn(code.userCode)
            } else if account.isSignedIn {
                if account.isBusy { ProgressView("Reading GitHub…").frame(maxWidth: .infinity).padding() }
            } else {
                signedOut
            }
            Divider()
            HStack {
                if let updated = account.updated {
                    Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if account.isSignedIn {
                    Button("Refresh") { Task { await account.refresh() } }
                        .keyboardShortcut("r").disabled(account.isBusy)
                }
            }
            HStack {
                Button("Open Dashboard") {
                    openWindow(id: "dashboard")
                    // A menu bar app is not in front on its own.
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("d")
                .buttonStyle(AccentButtonStyle())
                Spacer()
                Button("Settings…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
                .keyboardShortcut(",")
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(12)
        .frame(width: 340)
        .background(Color.rlBackground)
        .tint(.rlAccent)
        .onAppear {
            account.checkLoginItem()
            account.refreshIfStale()
        }
    }

    // A plain stack: ContentUnavailableView collapses to nothing in a menu bar window.
    private var signedOut: some View {
        VStack(spacing: 10) {
            Image(systemName: "bird").font(.largeTitle).foregroundStyle(.secondary)
            Text("Not signed in").font(.headline)
            Text("Repolark only reads. It never changes your repositories.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Sign In with GitHub") { account.signIn() }.buttonStyle(AccentButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func signingIn(_ code: String) -> some View {
        VStack(spacing: 10) {
            Text("Enter this code on GitHub").font(.headline)
            Text(code).font(.system(.title, design: .monospaced).bold()).textSelection(.enabled)
            Text("It is already copied. Waiting for you to approve…")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Open GitHub Again") { account.copyCodeAndOpenGitHub() }
                Button("Cancel") { account.cancelSignIn() }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func content(_ snapshot: Snapshot, _ menu: RepolarkCore.Menu) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text("@\(snapshot.account)").font(.headline)
                Text(menu.summary).font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            AsyncImage(url: snapshot.avatar) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
            }
            .frame(width: 32, height: 32)
            .clipShape(.circle)
            .accessibilityHidden(true)
        }
        if !snapshot.health.isEmpty {
            HealthBar(parts: snapshot.health).padding(10).card()
        }
        // Old data must not claim all is well.
        if menu.isAllClear && account.problem == nil {
            Label("Nothing needs you", systemImage: "checkmark.circle.fill").foregroundStyle(Color.rlGood)
        }
        section("Needs you", menu.needsYou)
        if menu.dependencyUpdates > 0 {
            VStack(alignment: .leading, spacing: 6) {
                header("Dependency updates")
                Link(destination: updatesPage(snapshot.account)) {
                    card(("shippingbox.fill", .secondary, "Dependency updates"), "^[\(menu.dependencyUpdates) update](inflect: true)",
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
            card(row.kind.look, LocalizedStringKey(row.title), row.note)
        }
        .buttonStyle(.plain)
        .help("\(row.note)\nRight-click to mute")
        .contextMenu {
            Button("Mute \(row.repo)") { account.setMuted(row.repo, true) }
        }
    }

    private func card(_ look: (symbol: String, color: Color, label: String), _ title: LocalizedStringKey, _ note: String) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol: look.symbol, color: look.color)
                .accessibilityLabel(look.label)
            VStack(alignment: .leading) {
                Text(title).fontWeight(.semibold)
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

    private func updatesPage(_ account: String) -> URL {
        var page = URLComponents(string: "https://github.com/pulls")!
        page.queryItems = [URLQueryItem(name: "q", value: "is:open is:pr user:\(account) author:app/dependabot author:app/renovate")]
        return page.url!
    }
}

/// One look per kind of row, shared by the menu and the dashboard.
extension Row.Kind {
    var look: (symbol: String, color: Color, label: String) {
        switch self {
        case .broken: ("xmark.octagon.fill", .red, "Broken")
        case .warning: ("exclamationmark.triangle.fill", .rlWarning, "Warning")
        case .review: ("arrow.up.right.circle.fill", .blue, "Review")
        case .pullRequest: ("arrow.triangle.pull", .blue, "Pull request")
        }
    }
}
