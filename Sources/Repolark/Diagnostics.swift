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
        for repo in snapshot.repos {
            if repo.alerts == .unavailable || repo.hasUnreadAlerts {
                result["Alerts · " + repo.id] = repo.alertProblem ?? "Missing or incomplete data. Check that Dependabot alerts are enabled and Repolark has read access."
            }
            if repo.isIncomplete {
                result["Repository · " + repo.id] = "Partial GitHub response. Check repository access and Checks permissions."
            }
        }
        return result
    }

    var body: some View {
        let errors = failures
        if !errors.isEmpty {
            Button { state.showing.toggle() } label: {
                Label("Unavailable sources (\(errors.count)) · Details", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.rlWarning)
            }
            .buttonStyle(.plain).padding(8)
            .popover(isPresented: $state.showing) {
                VStack(alignment: .leading) {
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            ForEach(errors.keys.sorted(), id: \.self) { key in
                                Text(key).bold()
                                Text(errors[key] ?? "")
                                Text("Last successful sync · \(account.syncDates[key]?.formatted() ?? "Never recorded")")
                                    .font(.caption).foregroundStyle(.secondary)
                                Divider()
                            }
                        }
                    }.frame(maxHeight: 320)
                    HStack {
                        Link("Review GitHub permissions ↗", destination: URL(string: "https://github.com/settings/installations")!)
                        Spacer()
                        Button("Retry") { Task { await account.refresh() } }.disabled(account.isBusy || account.isDemo)
                    }
                }.padding().frame(width: 340)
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
                Link("Run \(String(run)) · Last pass \(result.created_at.formatted()) ↗", destination: result.html_url)
            } else {
                Text("Run \(String(run)) · \(state.status)").foregroundStyle(.secondary)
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
        @Published var failed = false
    }
    @StateObject private var state = StateModel()

    let account: Account
    let pr: PullRequest

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Button(state.loading ? "Loading…" : state.failed ? "Retry diff" : "Load diff") {
                    state.loading = true
                    Task {
                        state.preview = try? await account.diff(pr)
                        state.failed = state.preview?.isEmpty ?? true
                        state.loading = false
                    }
                }.disabled(state.loading)
                Link("Files on GitHub ↗", destination: pr.url.appending(path: "files"))
            }
            if state.failed { Text("Diff unavailable. Check Pull requests read access.") }
            if let preview = state.preview {
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(preview.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                            Text(verbatim: line).foregroundStyle(line.hasPrefix("+") ? Color.rlGood : line.hasPrefix("-") ? .red : .primary)
                        }
                    }.font(.caption.monospaced()).textSelection(.enabled)
                }.frame(height: 300)
            }
        }
    }
}
