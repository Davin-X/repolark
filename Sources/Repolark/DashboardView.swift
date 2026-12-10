import Observation
import RepolarkCore
import SwiftUI

/// What you picked in the dashboard. Kept by the app, so it survives closing the window.
@MainActor @Observable final class Dashboard {
    var filter: RepoFilter? = .all
    var search = ""
}

struct DashboardView: View {
    let account: Account
    let dashboard: Dashboard

    var body: some View {
        @Bindable var dashboard = dashboard
        NavigationSplitView {
            List(RepoFilter.allCases, id: \.self, selection: $dashboard.filter) { filter in
                Label(title(filter), systemImage: symbol(filter))
                    .badge(account.snapshot?.repos(filter).count ?? 0)
            }
            .navigationSplitViewColumnWidth(200)
        } detail: {
            detail
                .navigationTitle(title(dashboard.filter ?? .all))
                .navigationSubtitle(subtitle)
                .searchable(text: $dashboard.search, prompt: "Search repositories")
                .toolbar {
                    Button { Task { await account.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .keyboardShortcut("r").disabled(!account.isSignedIn || account.isBusy)
                }
        }
        .frame(minWidth: 640, minHeight: 400)
    }

    private var subtitle: String {
        guard let snapshot = account.snapshot else { return "" }
        let updated = account.updated.map { " · updated \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        return "@\(snapshot.account)\(updated)"
    }

    @ViewBuilder private var detail: some View {
        VStack(spacing: 0) {
            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(8)
            }
            if let snapshot = account.snapshot {
                let repos = snapshot.repos(dashboard.filter ?? .all, matching: dashboard.search)
                if repos.isEmpty {
                    message("No repositories here")
                } else {
                    List(repos, id: \.id) { row($0) }
                }
            } else {
                message(account.isSignedIn ? "Reading GitHub…" : "Sign in from the menu bar bird to see your repositories.")
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ repo: Repo) -> some View {
        let isMuted = account.muted.contains(repo.id)
        return VStack(alignment: .leading, spacing: 6) {
            Link(destination: repo.url) {
                HStack(spacing: 10) {
                    let state = look(repo.state)
                    Image(systemName: state.symbol).foregroundStyle(state.color).frame(width: 18)
                        .accessibilityLabel(state.label)
                    VStack(alignment: .leading) {
                        Text(repo.name).fontWeight(.semibold)
                        Text(state.label).font(.caption).foregroundStyle(.secondary)
                    }
                    if isMuted { Image(systemName: "bell.slash").foregroundStyle(.secondary).accessibilityLabel("Muted") }
                    Spacer()
                    Text(checks(repo)).font(.caption).foregroundStyle(repo.checks == .failing ? .red : .secondary)
                        .frame(width: 130, alignment: .trailing)
                    Text(alerts(repo.alerts)).font(.caption).foregroundStyle(repo.alerts.isSerious ? .red : .secondary)
                        .frame(width: 120, alignment: .trailing)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            ForEach(repo.pullRequests, id: \.url) { pr in
                Link(destination: pr.url) {
                    Label("#\(String(pr.number)) \(pr.title)\(trouble(pr))", systemImage: "arrow.triangle.pull")
                        .font(.caption).lineLimit(1)
                }
                .padding(.leading, 28)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button(isMuted ? "Unmute \(repo.id)" : "Mute \(repo.id)") { account.setMuted(repo.id, !isMuted) }
        }
    }

    private func title(_ filter: RepoFilter) -> String {
        switch filter {
        case .all: "All Repositories"
        case .needsAttention: "Needs Attention"
        case .withPullRequests: "Pull Requests"
        case .healthy: "Healthy"
        }
    }

    private func symbol(_ filter: RepoFilter) -> String {
        switch filter {
        case .all: "square.stack"
        case .needsAttention: "exclamationmark.triangle"
        case .withPullRequests: "arrow.triangle.pull"
        case .healthy: "checkmark.circle"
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

    private func checks(_ repo: Repo) -> String {
        switch repo.checks {
        case .passing: "\(repo.defaultBranch) passing"
        case .failing: "\(repo.defaultBranch) failing"
        case .running: "\(repo.defaultBranch) running"
        case .none: "No checks"
        }
    }

    private func alerts(_ alerts: Alerts) -> String {
        if alerts == .unavailable { return "Alerts unavailable" }
        return alerts.count == 0 ? "No alerts" : "\(alerts.count) alert\(alerts.count == 1 ? "" : "s")"
    }

    private func trouble(_ pr: PullRequest) -> String {
        if pr.hasConflicts { return " · conflicts" }
        if pr.checks == .failing { return " · checks failing" }
        if pr.changesRequested { return " · changes requested" }
        return ""
    }
}
