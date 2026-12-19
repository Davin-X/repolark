import RepolarkCore
import RepolarkGitHub
import SwiftUI

struct SourceStatus: View {
    private final class StateModel: ObservableObject {
        @Published var showing = false
    }
    @StateObject private var state = StateModel()

    let account: Account

    private var failures: [String: String] {
        guard let snapshot = account.snapshot else { return [:] }
        var result = snapshot.sourceErrors
        if snapshot.inbox == nil {
            result["Reviews"] = result["Reviews"] ?? "GitHub returned incomplete review data. Check Pull requests read access."
            result["Issues"] = "Skipped because the inbox request failed."
        } else if snapshot.inbox?.unansweredIssues == nil && result["Issues"] == nil {
            result["Issues"] = "GitHub returned incomplete issue data. Check Issues read access."
        }
        for repo in snapshot.repos where !account.muted.contains(repo.id) {
            if !repo.alertsDisabled && (repo.alerts == .unavailable || repo.hasUnreadAlerts) {
                result["Alerts · " + repo.id] = repo.alertProblem ?? "Missing or incomplete data. Check that Dependabot alerts are enabled and Repolark has read access."
            }
            if !repo.hasAllChecks && repo.checks != .none {
                result["Checks · " + repo.id] = "Only some check names were returned. Open GitHub for the full list."
            }
            if repo.isIncomplete {
                result["Repository · " + repo.id] = "Partial GitHub response. Check repository access and Checks permissions."
            }
        }
        return result
    }

    var body: some View {
        let errors = failures
        if let snapshot = account.snapshot {
            Button { state.showing.toggle() } label: {
                Label(errors.isEmpty ? "Source health · Details" : "Source health · \(errors.count) gaps",
                      systemImage: errors.isEmpty ? "info.circle" : "exclamationmark.triangle.fill")
                    .foregroundStyle(errors.isEmpty ? Color.rlAccent : Color.rlWarning)
            }
            .buttonStyle(.plain)
            .font(.rlMeta.weight(.medium))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.rlWarning.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            .padding(.horizontal, 12).padding(.top, 8)
            .popover(isPresented: $state.showing) {
                VStack(alignment: .leading) {
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            Text("Coverage · Unmuted repositories").font(.rlHeading)
                            Text(account.isDemo ? "Demo data" : "Snapshot · \(account.updated?.formatted() ?? "No sync recorded")")
                            let repos = snapshot.repos.filter { !account.muted.contains($0.id) }
                            let off = repos.filter(\.alertsDisabled).count
                            let alerts = repos.filter { $0.alerts != .unavailable && !$0.hasUnreadAlerts }.count
                            let checks = repos.filter { !$0.isIncomplete && ($0.hasAllChecks || $0.checks == .none) }.count
                            Text("Alerts · \(alerts) of \(repos.count - off) fully read")
                            if off > 0 { Text("Alerts turned off in \(off) · enable them in the repository's security settings") }
                            Text("Checks · \(checks) of \(repos.count) fully read")
                            Text("PRs · \(repos.reduce(0) { $0 + $1.pullRequests.count }) loaded · \(repos.reduce(0) { $0 + $1.unlistedPullRequests }) unlisted")
                            if let inbox = snapshot.inbox {
                                Text("Reviews · \(inbox.reviewRequests.count) of \(inbox.reviewRequestCount)")
                                if let issues = inbox.unansweredIssues {
                                    Text("Issues · \(issues.count) of \(inbox.unansweredIssueCount)")
                                }
                            }
                            if !account.isDemo {
                                ForEach(["Repositories", "Reviews", "Issues"], id: \.self) { source in
                                    let stamp = account.syncDates[source]?.formatted() ?? "Never synced"
                                    Text("\(source) · \(errors[source] == nil ? "Last sync" : "Unavailable · Last success") · \(stamp)")
                                        .font(.rlMeta)
                                }
                            }
                            Divider()
                            ForEach(errors.keys.sorted(), id: \.self) { key in
                                Text(key).bold().accessibilityAddTraits(.isHeader)
                                Text(errors[key] ?? "")
                                Text("Last successful sync · \(account.syncDates[key]?.formatted() ?? "Never recorded")")
                                    .font(.rlMeta).foregroundStyle(Color.rlMuted)
                                Divider()
                            }
                        }
                    }.frame(height: 335)
                    HStack {
                        Link("Review GitHub permissions ↗", destination: URL(string: "https://github.com/settings/installations")!).buttonStyle(DashboardLinkStyle())
                        Spacer()
                        Button("Retry") { Task { await account.refresh() } }.disabled(account.isBusy || account.isDemo)
                    }
                }.padding().frame(width: 405)
            }
        }
    }
}

func workflowRuns(_ repo: Repo) -> [Int] {
    let ids = repo.failedChecks.compactMap { check -> Int? in
        guard GitHub.jobID(check.url, repo: repo.id) != nil, let url = check.url else { return nil }
        return Int(url.path().split(separator: "/")[4])
    }
    return Set(ids).sorted()
}

struct PreviousRun: View {
    private final class StateModel: ObservableObject {
        @Published var result: GitHub.Run?
        @Published var status = "Looking for last pass…"
    }
    @StateObject private var state = StateModel()

    let account: Account
    let repo: String
    let run: Int

    var body: some View {
        Group {
            if let result = state.result {
                Link("Run \(String(run)) · Last pass \(result.created_at.formatted()) ↗", destination: result.html_url).buttonStyle(DashboardLinkStyle())
            } else {
                Text("Run \(String(run)) · \(state.status)").foregroundStyle(Color.rlMuted)
            }
        }.font(.callout).task(id: run) {
            do {
                state.result = try await account.previousSuccess(repo, run: run)
                state.status = "No earlier pass on this branch"
            } catch { state.status = "Last pass unavailable · Check Actions access" }
        }
    }
}

struct DiffPreview: View {
    private final class StateModel: ObservableObject {
        @Published var preview: String?
        @Published var loading = false
        @Published var failure: String?
    }
    @StateObject private var state = StateModel()

    let account: Account
    let pr: PullRequest

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Button(state.loading ? "Loading…" : state.failure != nil ? "Retry diff" : "Load diff") {
                    state.loading = true
                    Task {
                        do {
                            state.preview = try await account.diff(pr)
                            state.failure = nil
                        } catch {
                            state.preview = nil
                            state.failure = error.localizedDescription
                        }
                        state.loading = false
                    }
                }.buttonStyle(AccentButtonStyle(isQuiet: true)).disabled(state.loading)
                Link("Files on GitHub ↗", destination: pr.url.appending(path: "files")).buttonStyle(DashboardLinkStyle())
            }
            if let failure = state.failure { Text("Diff unavailable · \(failure) Open the files on GitHub.") }
            if state.preview?.isEmpty == true { Text("No text changes to preview.") }
            if let preview = state.preview {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(preview.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line).foregroundStyle(line.hasPrefix("+") ? Color.rlGood : line.hasPrefix("-") ? .rlDanger : .primary)
                        }
                    }.font(.rlMeta.monospaced()).textSelection(.enabled)
                }.frame(height: 300)
            }
        }
    }
}

extension GitHub.JobLog {
    var rootError: String? {
        guard case .text(let text) = self else { return nil }
        let lines = text.split(whereSeparator: \.isNewline)
        if let start = lines.firstIndex(where: { $0.contains("Traceback (most recent call last)") }),
           let exception = lines.dropFirst(start + 1).first(where: { $0.first?.isWhitespace == false && $0 != "…" }) {
            return String(exception)
        }
        // Match diagnostics, not counters, command flags or successful test summaries.
        return lines.first { line in
            line.contains(/^\s*FAILED\s+\S/) ||
                line.contains(/(?i)(?:^|\s)(?:fatal error:|error(?: [a-z]+\d+)?:|assertionerror:|panic:)/)
        }.map(String.init)
    }
}
