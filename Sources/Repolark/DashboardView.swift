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
        let selected = entries.first { $0.id == dashboard.selection }
        NavigationSplitView {
            List(RepoFilter.allCases, id: \.self, selection: $dashboard.filter) { filter in
                Label(title(filter), systemImage: symbol(filter))
                    .badge(count(filter))
            }
            .navigationSplitViewColumnWidth(200)
        } content: {
            list(entries)
                .navigationTitle(title(filter))
                .navigationSubtitle(subtitle)
                .navigationSplitViewColumnWidth(min: 240, ideal: 300)
                .searchable(text: $dashboard.search, prompt: "Search")
                .toolbar {
                    Button { Task { await account.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .keyboardShortcut("r").disabled(!account.isSignedIn || account.isBusy)
                }
        } detail: {
            if let selected {
                detail(selected)
            } else {
                message("Select an item to see why it needs you.")
            }
        }
        .frame(minWidth: 820, minHeight: 440)
    }

    private var subtitle: String {
        guard let snapshot = account.snapshot else { return "" }
        let updated = account.updated.map { " · updated \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        return "@\(snapshot.account)\(updated)"
    }

    // MARK: Middle column

    private func entries(_ filter: RepoFilter) -> [Entry] {
        guard let snapshot = account.snapshot else { return [] }
        if filter == .inbox {
            guard let visible = account.visible else { return [] }
            return RepolarkCore.Menu(visible).inbox
                .filter { dashboard.search.isEmpty || $0.title.localizedCaseInsensitiveContains(dashboard.search) }
                .map { row in
                    let (symbol, color, label): (String, Color, String) = switch row.kind {
                    case .broken: ("xmark.octagon.fill", .red, "Broken")
                    case .warning: ("exclamationmark.triangle.fill", .orange, "Warning")
                    case .review: ("arrow.up.right.circle.fill", .blue, "Review")
                    case .pullRequest: ("arrow.triangle.pull", .blue, "Pull request")
                    }
                    return Entry(id: row.id, repo: row.repo, url: row.url, title: row.title, note: row.note,
                                 symbol: symbol, color: color, label: label)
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

    @ViewBuilder private func list(_ entries: [Entry]) -> some View {
        @Bindable var dashboard = dashboard
        VStack(spacing: 0) {
            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(8)
            }
            if account.snapshot == nil {
                message(account.isSignedIn ? "Reading GitHub…" : "Sign in from the menu bar bird to see your repositories.")
            } else if entries.isEmpty {
                message("Nothing here")
            } else {
                List(entries, selection: $dashboard.selection) { entry in
                    HStack(spacing: 10) {
                        Image(systemName: entry.symbol).foregroundStyle(entry.color).frame(width: 18)
                            .accessibilityLabel(entry.label)
                        VStack(alignment: .leading) {
                            Text(entry.title).fontWeight(.semibold)
                            Text(entry.note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .padding(.vertical, 3)
                    .accessibilityElement(children: .combine)
                }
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
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(repo?.name ?? entry.title).font(.title2.bold()).textSelection(.enabled)
                    Text(repo.map(status) ?? "\(entry.repo) · \(entry.note)").foregroundStyle(.secondary)
                    HStack {
                        Button("Open on GitHub") { openURL(entry.url) }
                        muteButton(entry.repo)
                    }
                }
                if let repo {
                    checks(repo)
                    section("Security alerts") {
                        if repo.alerts == .unavailable {
                            Text("Unavailable").foregroundStyle(.secondary)
                        } else if repo.alerts.count == 0 {
                            Text("None").foregroundStyle(.secondary)
                        } else {
                            Link("\(repo.alerts.count) open\(repo.alerts.isSerious ? ", serious" : "")",
                                 destination: repo.url.appending(path: "security/dependabot"))
                        }
                    }
                    section("Pull requests") {
                        if repo.pullRequests.isEmpty { Text("None open").foregroundStyle(.secondary) }
                        ForEach(repo.pullRequests, id: \.url) { pr in
                            Link("#\(String(pr.number)) \(pr.title)\(trouble(pr))", destination: pr.url)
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

    private func checks(_ repo: Repo) -> some View {
        section("Checks on \(repo.defaultBranch)") {
            if repo.checkRuns.isEmpty { Text("None reported").foregroundStyle(.secondary) }
            // Failing first, then ignored, then the rest.
            let sorted = repo.checkRuns.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            ForEach(sorted, id: \.offset) { _, check in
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
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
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
        case .failing: ("xmark.circle.fill", .red, "Failing")
        case .passing: ("checkmark.circle.fill", .green, "Passing")
        case .running: ("clock.fill", .purple, "Running")
        case .none: ("minus.circle", .secondary, "No result")
        }
    }

    private func title(_ filter: RepoFilter) -> String {
        switch filter {
        case .inbox: "Inbox"
        case .broken: "Broken"
        case .dependencyUpdates: "Dependency Updates"
        case .withPullRequests: "Pull Requests"
        case .healthy: "Healthy"
        case .all: "All Repositories"
        case .muted: "Muted"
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
        case .check: ("exclamationmark.triangle.fill", .orange, "Worth a look")
        case .pullRequestsOpen: ("arrow.triangle.pull", .blue, "Pull requests open")
        case .running: ("clock.fill", .purple, "Running")
        case .incomplete: ("questionmark.circle", .orange, "Could not read everything")
        case .healthy: ("checkmark.circle.fill", .green, "Healthy")
        case .alertsUnknown: ("questionmark.circle", .secondary, "Passing, alerts unknown")
        case .noChecks: ("minus.circle", .secondary, "No checks")
        }
    }

    private func trouble(_ pr: PullRequest) -> String {
        if pr.hasConflicts { return " · conflicts" }
        if pr.checks == .failing { return " · checks failing" }
        if pr.changesRequested { return " · changes requested" }
        return ""
    }
}
