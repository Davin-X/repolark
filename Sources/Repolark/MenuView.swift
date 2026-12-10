import RepolarkCore
import SwiftUI

struct MenuView: View {
    let account: Account
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let snapshot = account.visible {
                let menu = RepolarkCore.Menu(snapshot)
                // A long list scrolls instead of running off the screen.
                if menu.needsYou.count + menu.stuckUpdates.count + menu.worthALook.count + account.muted.count > 6 {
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
                Toggle("Open at Login", isOn: Binding(get: { account.opensAtLogin }, set: { account.setOpensAtLogin($0) }))
                    .toggleStyle(.checkbox)
                Spacer()
                Button("Open Dashboard") {
                    openWindow(id: "dashboard")
                    // A menu bar app is not in front on its own.
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("d")
            }
            HStack {
                if let updated = account.updated {
                    Text("Updated \(updated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if account.isSignedIn {
                    Button("Refresh") { Task { await account.refresh() } }
                        .keyboardShortcut("r").disabled(account.isBusy)
                    Button("Sign Out") { account.signOut() }
                }
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(12)
        .frame(width: 340)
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
            Button("Sign in with GitHub") { account.signIn() }.buttonStyle(.borderedProminent)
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
        // Old data must not claim all is well.
        if menu.isAllClear && account.problem == nil {
            Label("Nothing needs you", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        }
        section("Needs you", menu.needsYou)
        if menu.dependencyUpdates > 0 {
            VStack(alignment: .leading, spacing: 6) {
                header("Dependency updates")
                Link(destination: updatesPage(snapshot.account)) {
                    card("shippingbox.fill", .secondary, "^[\(menu.dependencyUpdates) update](inflect: true)",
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
        if !account.muted.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("MUTED").font(.caption.bold()).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                ForEach(account.muted.sorted(), id: \.self) { repo in
                    HStack {
                        Text(repo).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Unmute") { account.setMuted(repo, false) }
                            .controlSize(.small).accessibilityLabel("Unmute \(repo)")
                    }
                }
            }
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
        Text(title.uppercased()).font(.caption.bold()).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func link(_ row: Row) -> some View {
        Link(destination: row.url) {
            card(symbol(row.kind), color(row.kind), LocalizedStringKey(row.title), row.note)
        }
        .buttonStyle(.plain)
        .help("\(row.note)\nRight-click to mute")
        .contextMenu {
            Button("Mute \(row.repo)") { account.setMuted(row.repo, true) }
        }
    }

    private func card(_ symbol: String, _ color: Color, _ title: LocalizedStringKey, _ note: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 18)
            VStack(alignment: .leading) {
                Text(title).fontWeight(.semibold)
                Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
    }

    private func updatesPage(_ account: String) -> URL {
        var page = URLComponents(string: "https://github.com/pulls")!
        page.queryItems = [URLQueryItem(name: "q", value: "is:open is:pr user:\(account) author:app/dependabot author:app/renovate")]
        return page.url!
    }

    private func symbol(_ kind: Row.Kind) -> String {
        switch kind {
        case .broken: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .review: "arrow.up.right.circle.fill"
        case .pullRequest: "arrow.triangle.pull"
        }
    }

    private func color(_ kind: Row.Kind) -> Color {
        switch kind {
        case .broken: .red
        case .warning: .orange
        case .review, .pullRequest: .blue
        }
    }
}
