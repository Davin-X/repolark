import Observation
import RepolarkCore
import SwiftUI

/// What you picked in the dashboard. Kept by the app, so it survives closing the window.
@MainActor @Observable final class Dashboard {
    var filter: RepoFilter? = .inbox
    var selection: String?
    var search = ""
}

/// One line of the middle column: an inbox item or a repository.
private struct Entry: Identifiable {
    let id: String
    let repo: String
    let url: URL
    let title: String
    let note: String
    let symbol: String
    let color: Color
    let label: String
}

struct DashboardView: View {
    let account: Account
    let dashboard: Dashboard
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var dashboard = dashboard
        let filter = dashboard.filter ?? .inbox
        let entries = entries(filter)
        // The first item is open until you pick one, so the details are never blank.
        let selected = entries.first { $0.id == dashboard.selection } ?? entries.first
        NavigationSplitView {
            List(RepoFilter.allCases, id: \.self, selection: $dashboard.filter) { filter in
                let count = count(filter)
                Label {
                    Text(title(filter))
                } icon: {
                    IconTile(symbol: symbol(filter), color: color(filter), size: 20, isSolid: true)
                        .opacity(count == 0 ? 0.45 : 1)
                }
                .badge(count)
                .padding(.vertical, 2)
            }
            .safeAreaInset(edge: .top) {
                if let visible = account.visible { ProfilePanel(snapshot: visible) }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    SettingsLink { Label("Settings", systemImage: "gearshape") }
                        .buttonStyle(.borderless)
                    Spacer()
                    ThemeButton()
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .navigationSplitViewColumnWidth(200)
        } detail: {
            VStack(spacing: 0) {
                if let visible = account.visible { overview(RepolarkCore.Menu(visible), visible) }
                HStack(spacing: 0) {
                    list(entries, filter, selected: selected?.id).frame(width: 340)
                    Divider()
                    Group {
                        if !account.isSignedIn && account.snapshot == nil {
                            SignInView(account: account).frame(maxWidth: 340)
                        } else if let selected, let pr = account.snapshot?.pullRequest(at: selected.url) {
                            detail(selected, pr)
                        } else if let selected {
                            detail(selected)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color.rlBackground)
            .navigationTitle(title(filter))
            .toolbar {
                Button { Task { await account.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").disabled(!account.isSignedIn || account.isBusy)
                    .help("Refresh")
            }
            .searchable(text: $dashboard.search, prompt: "Search")
        }
        .tint(.rlAccent)
        .frame(minWidth: 940, minHeight: 560)
        // "Keep in Menu Bar" hid the Dock icon; the dashboard brings it back.
        .onAppear { NSApp.setActivationPolicy(.regular) }
    }

    private var isAllClear: Bool { account.visible.map { RepolarkCore.Menu($0).isAllClear } ?? false }

    private func overview(_ menu: RepolarkCore.Menu, _ snapshot: Snapshot) -> some View {
        let updated = account.updated.map { " · updated \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        let health = snapshot.health
        let healthy = health.first { $0.health == .healthy }?.count ?? 0
        // The Inbox also lists these, so say so: otherwise its number looks wrong.
        let rest = menu.inbox.count - menu.needsYou.count
        let more = rest > 0 ? "\(rest) more in the Inbox · " : ""
        // Old or partial data must not claim all is well.
        let isClear = menu.isAllClear && account.problem == nil
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    if menu.badge > 0 {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(menu.badge)").font(.system(size: 30, weight: .bold, design: .rounded))
                                .monospacedDigit().foregroundStyle(Color.rlAccent)
                            Text(menu.badge == 1 ? "needs you" : "need you").font(.title3).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(isClear ? "All clear" : "Nothing urgent")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(isClear ? Color.rlGood : Color.primary)
                    }
                    Text("\(more)\(healthy) of \(snapshot.repos.count) healthy\(updated)").font(.callout).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Spacer()
            }
            if !health.isEmpty { HealthBar(parts: health) }
        }
        .padding(18)
        .card()
        .padding([.horizontal, .top], 16)
        .padding(.bottom, 8)
    }

    // MARK: Middle column

    private func entries(_ filter: RepoFilter) -> [Entry] {
        guard let snapshot = account.snapshot else { return [] }
        if filter == .inbox {
            guard let visible = account.visible else { return [] }
            return RepolarkCore.Menu(visible).inbox
                .filter { dashboard.search.isEmpty || $0.title.localizedCaseInsensitiveContains(dashboard.search) }
                .map { row in
                    let look = row.kind.look
                    return Entry(id: row.id, repo: row.repo, url: row.url, title: row.title, note: row.note,
                                 symbol: look.symbol, color: look.color, label: look.label)
                }
        }
        return snapshot.repos(filter, muted: account.muted, matching: dashboard.search).map { repo in
            let state = look(repo.state)
            let muted = account.muted.contains(repo.id) ? " · muted" : ""
            return Entry(id: repo.id, repo: repo.id, url: repo.url, title: repo.name, note: state.label + muted,
                         symbol: state.symbol, color: state.color, label: state.label)
        }
    }

    private func count(_ filter: RepoFilter) -> Int {
        if filter == .inbox { return account.visible.map { RepolarkCore.Menu($0).inbox.count } ?? 0 }
        return account.snapshot?.repos(filter, muted: account.muted).count ?? 0
    }

    @ViewBuilder private func list(_ entries: [Entry], _ filter: RepoFilter, selected: String?) -> some View {
        VStack(spacing: 0) {
            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.rlWarning).padding(8)
            }
            if account.snapshot == nil {
                message(account.isSignedIn ? "Reading GitHub…" : "Sign in to see your repositories.")
            } else if entries.isEmpty {
                message(filter == .inbox && dashboard.search.isEmpty && account.problem == nil && isAllClear ? "Nothing needs you" : "Nothing here")
            } else {
                List(entries, selection: Binding(get: { selected }, set: { dashboard.selection = $0 })) { entry in
                    HStack(spacing: 10) {
                        IconTile(symbol: entry.symbol, color: entry.color)
                            .accessibilityLabel(entry.label)
                        VStack(alignment: .leading) {
                            Text(entry.title).fontWeight(.semibold)
                            Text(entry.note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .padding(.vertical, 5)
                    .accessibilityElement(children: .combine)
                    .listRowSeparator(.hidden)
                }
                .scrollContentBackground(.hidden)
                // The primary action is Return or a double click.
                .contextMenu(forSelectionType: String.self) { ids in
                    if let entry = entries.first(where: { ids.contains($0.id) }) {
                        Button("Open on GitHub") { openURL(entry.url) }
                        muteButton(entry.repo)
                    }
                } primaryAction: { ids in
                    if let entry = entries.first(where: { ids.contains($0.id) }) { openURL(entry.url) }
                }
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Details

    private func detail(_ entry: Entry) -> some View {
        let repo = account.snapshot?.repos.first { $0.id == entry.repo }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header(entry, title: repo?.name ?? entry.title,
                       subtitle: repo.map(status) ?? "\(entry.repo) · \(entry.note)")
                if let repo {
                    checks(repo)
                    section("Security alerts") {
                        if repo.alerts == .unavailable {
                            Text("Unavailable").foregroundStyle(.secondary)
                        } else if repo.alerts.count == 0 {
                            Text("None").foregroundStyle(.secondary)
                        } else {
                            Link(repo.alerts.summary,
                                 destination: repo.url.appending(path: "security/dependabot"))
                        }
                    }
                    section("Pull requests") {
                        if repo.pullRequests.isEmpty { Text("None open").foregroundStyle(.secondary) }
                        ForEach(repo.pullRequests, id: \.url) { pr in
                            Link("#\(String(pr.number)) \(pr.title)\(pr.trouble.map { " · \($0)" } ?? "")", destination: pr.url)
                        }
                    }
                    if let commit = repo.lastCommit {
                        section("Last commit") {
                            Text(commit)
                            if let date = repo.lastCommitDate {
                                Text(date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    private func detail(_ entry: Entry, _ pr: PullRequest) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header(entry, title: pr.title.isEmpty ? pr.label : pr.title,
                       subtitle: "\(pr.repo) #\(String(pr.number))\(pr.author.isEmpty ? "" : " by \(pr.author)")")
                section("Status") {
                    let state = look(Check(name: "", state: pr.checks))
                    Label {
                        Text("Checks: \(state.label.lowercased())")
                    } icon: {
                        Image(systemName: state.symbol).foregroundStyle(state.color)
                    }
                    if pr.hasConflicts { Text("Has merge conflicts") }
                    if pr.changesRequested { Text("Changes requested") }
                    Text(entry.note).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    private func header(_ entry: Entry, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: entry.symbol, color: entry.color, size: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title2.bold()).textSelection(.enabled)
                Text(subtitle).foregroundStyle(.secondary)
                HStack {
                    Button("Open on GitHub") { openURL(entry.url) }.buttonStyle(AccentButtonStyle())
                    muteButton(entry.repo)
                }
                .padding(.top, 4)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func checks(_ repo: Repo) -> some View {
        section("Checks on \(repo.defaultBranch)") {
            if repo.checkRuns.isEmpty { Text("None reported").foregroundStyle(.secondary) }
            // Failing first, then ignored, then the rest.
            let sorted = repo.checkRuns.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            ForEach(sorted, id: \.offset) { offset, check in
                if offset != sorted.first?.offset { Divider() }
                HStack {
                    let state = look(check)
                    Image(systemName: state.symbol).foregroundStyle(state.color).frame(width: 18)
                        .accessibilityLabel(state.label)
                    if let url = check.url {
                        Link(check.name, destination: url)
                    } else {
                        Text(check.name)
                    }
                    Spacer()
                    if check.isIgnored {
                        Button("Stop Ignoring") { account.setIgnored(repo.id, check.name, false) }
                            .controlSize(.small).accessibilityLabel("Stop ignoring \(check.name)")
                    } else if check.state == .failing {
                        Button("Ignore") { account.setIgnored(repo.id, check.name, true) }
                            .controlSize(.small).accessibilityLabel("Ignore \(check.name)")
                            .help("This check will no longer turn \(repo.name) red")
                    }
                }
            }
            if !repo.hasAllChecks && !repo.checkRuns.isEmpty {
                Text("Not every check is listed, so ignoring cannot turn this one green.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func muteButton(_ repo: String) -> some View {
        let isMuted = account.muted.contains(repo)
        return Button(isMuted ? "Unmute" : "Mute") { account.setMuted(repo, !isMuted) }
            .accessibilityLabel("\(isMuted ? "Unmute" : "Mute") \(repo)")
    }

    private func status(_ repo: Repo) -> String {
        switch repo.checks {
        case .passing: "\(repo.defaultBranch) is passing"
        case .failing:
            "\(repo.defaultBranch) is failing" + (repo.failingSince.map { " since \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
        case .running: "\(repo.defaultBranch) is running"
        case .none: "No checks count on \(repo.defaultBranch)"
        }
    }

    private func rank(_ check: Check) -> Int {
        if check.isIgnored { 1 } else if check.state == .failing { 0 } else { 2 }
    }

    private func look(_ check: Check) -> (symbol: String, color: Color, label: String) {
        if check.isIgnored { return ("eye.slash", .secondary, "Ignored") }
        return switch check.state {
        case .failing: ("xmark.octagon.fill", .red, "Failing")
        case .passing: ("checkmark.circle.fill", .rlGood, "Passing")
        case .running: ("clock.fill", .purple, "Running")
        case .none: ("minus.circle", .secondary, "No result")
        }
    }

    private func title(_ filter: RepoFilter) -> String {
        switch filter {
        case .inbox: "Inbox"
        case .broken: "Broken"
        case .dependencyUpdates: "Updates"
        case .withPullRequests: "Pull Requests"
        case .healthy: "Healthy"
        case .all: "All Repositories"
        case .muted: "Muted"
        }
    }

    private func color(_ filter: RepoFilter) -> Color {
        switch filter {
        case .inbox: .rlAccent
        case .broken: .red
        case .dependencyUpdates: .purple
        case .withPullRequests: .blue
        case .healthy: .rlGood
        case .all: .teal
        case .muted: .gray
        }
    }

    private func symbol(_ filter: RepoFilter) -> String {
        switch filter {
        case .inbox: "tray"
        case .broken: "xmark.octagon"
        case .dependencyUpdates: "shippingbox"
        case .withPullRequests: "arrow.triangle.pull"
        case .healthy: "checkmark.circle"
        case .all: "square.stack"
        case .muted: "bell.slash"
        }
    }

    private func look(_ state: RepoState) -> (symbol: String, color: Color, label: String) {
        switch state {
        case .broken: ("xmark.octagon.fill", .red, "Broken")
        case .check: ("exclamationmark.triangle.fill", .rlWarning, "Worth a look")
        case .pullRequestsOpen: ("arrow.triangle.pull", .blue, "Pull requests open")
        case .running: ("clock.fill", .purple, "Running")
        case .incomplete: ("questionmark.circle", .rlWarning, "Could not read everything")
        case .healthy: ("checkmark.circle.fill", .rlGood, "Healthy")
        case .alertsUnknown: ("questionmark.circle", .secondary, "Passing, alerts unknown")
        case .noChecks: ("minus.circle", .secondary, "No checks")
        }
    }
}
