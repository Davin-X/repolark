import Foundation

/// In order of urgency.
public enum RepoState: Int, Sendable {
    case broken, check, pullRequestsOpen, running, healthy, alertsUnknown, noChecks
}

extension Repo {
    public var state: RepoState {
        if checks == .failing || alerts.isSerious { return .broken }
        if alerts.count > 0 || pullRequests.contains(where: { $0.hasConflicts || $0.checks == .failing }) { return .check }
        if !pullRequests.isEmpty { return .pullRequestsOpen }
        switch checks {
        case .running: return .running
        case .passing: return alerts == .unavailable ? .alertsUnknown : .healthy
        case .failing, .none: return .noChecks
        }
    }
}

public struct Row: Sendable, Identifiable {
    public enum Kind: Sendable { case broken, warning, running, review }

    public let kind: Kind
    public let title: String
    public let note: String
    public let url: URL
    public let repo: String

    public var id: String { url.absoluteString + note }
}

/// What the menu bar shows.
public struct Menu: Sendable {
    public private(set) var broken: [Row] = []
    public private(set) var running: [Row] = []
    public private(set) var waiting: [Row] = []
    public private(set) var dependencyUpdates = 0
    public private(set) var unknownAlerts = 0
    /// Only what needs action now: red repos and review requests.
    public private(set) var badge = 0
    /// False when anything needs you, or part of the answer is missing.
    public private(set) var isAllClear = false
    /// One line for the top of the menu.
    public private(set) var summary = ""

    public init(_ snapshot: Snapshot) {
        for repo in snapshot.repos {
            var why = repo.checks == .failing ? ["\(repo.defaultBranch) failing"] : []
            let alerts = repo.alerts.count
            if alerts > 0 { why.append("\(alerts) alert\(alerts == 1 ? "" : "s")") }
            if !why.isEmpty {
                let page = repo.checks == .failing ? "actions" : "security/dependabot"
                broken.append(Row(kind: repo.state == .broken ? .broken : .warning, title: repo.name,
                                  note: why.joined(separator: " · "), url: repo.url.appending(path: page), repo: repo.id))
            }
            if repo.checks == .running {
                running.append(Row(kind: .running, title: repo.name, note: repo.defaultBranch,
                                   url: repo.url.appending(path: "actions"), repo: repo.id))
            }
            if repo.alerts == .unavailable { unknownAlerts += 1 }
            for pr in repo.pullRequests {
                if pr.isDependencyUpdate { dependencyUpdates += 1 }
                addRunning(pr)
                if pr.isMine { addIfStuck(pr) }
            }
        }
        for pr in snapshot.inbox?.mineElsewhere ?? [] {
            addRunning(pr)
            addIfStuck(pr)
        }
        let reviews = (snapshot.inbox?.reviewRequests ?? []).map {
            Row(kind: .review, title: $0.label, note: "review", url: $0.url, repo: $0.repo)
        }
        waiting.insert(contentsOf: reviews, at: 0)
        broken = broken.filter { $0.kind == .broken } + broken.filter { $0.kind != .broken }
        badge = broken.filter { $0.kind == .broken }.count + (snapshot.inbox?.reviewRequestCount ?? 0)
        isAllClear = broken.isEmpty && waiting.isEmpty && snapshot.inbox != nil && badge == 0 && unknownAlerts == 0

        let red = broken.filter { $0.kind == .broken }.count
        let toReview = snapshot.inbox?.reviewRequestCount ?? 0
        var parts: [String] = []
        if red > 0 { parts.append("\(red) broken") }
        if toReview > 0 { parts.append("\(toReview) to review") }
        parts.append("\(snapshot.repos.count) repo\(snapshot.repos.count == 1 ? "" : "s")")
        summary = parts.joined(separator: " · ")
    }

    private mutating func addRunning(_ pr: PullRequest) {
        guard pr.checks == .running else { return }
        running.append(Row(kind: .running, title: pr.label, note: "PR checks", url: pr.url.appending(path: "checks"), repo: pr.repo))
    }

    private mutating func addIfStuck(_ pr: PullRequest) {
        let note: String
        if pr.hasConflicts { note = "conflicts" }
        else if pr.checks == .failing { note = "checks failing" }
        else if pr.changesRequested { note = "changes requested" }
        else { return }
        waiting.append(Row(kind: .warning, title: pr.label, note: note, url: pr.url, repo: pr.repo))
    }
}

extension Snapshot {
    /// Without the muted repositories ("owner/name"), so they are neither shown nor counted.
    public func muting(_ muted: Set<String>) -> Snapshot {
        var kept = self
        kept.repos.removeAll { muted.contains($0.id) }
        if var inbox = kept.inbox {
            let before = inbox.reviewRequests.count
            inbox.reviewRequests.removeAll { muted.contains($0.repo) }
            inbox.reviewRequestCount -= before - inbox.reviewRequests.count
            inbox.mineElsewhere.removeAll { muted.contains($0.repo) }
            kept.inbox = inbox
        }
        return kept
    }
}

public enum RepoFilter: CaseIterable, Sendable {
    case all, needsAttention, withPullRequests, healthy

    public func includes(_ repo: Repo) -> Bool {
        switch self {
        case .all: true
        case .needsAttention: repo.state == .broken || repo.state == .check
        case .withPullRequests: !repo.pullRequests.isEmpty
        case .healthy: repo.state == .healthy
        }
    }
}

extension Snapshot {
    /// The dashboard's list: most urgent first, then by name.
    public func repos(_ filter: RepoFilter, matching search: String = "") -> [Repo] {
        repos.filter { filter.includes($0) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
            .sorted { ($0.state.rawValue, $0.name.lowercased()) < ($1.state.rawValue, $1.name.lowercased()) }
    }
}

public struct Breakage: Sendable, Equatable {
    public let repo: String
    public let message: String
    public let url: URL
}

/// What broke since `seen`, and what to remember. The first run (`seen` is nil) only remembers.
public func news(in repos: [Repo], since seen: Set<String>?) -> (new: [Breakage], remember: Set<String>) {
    var new: [Breakage] = []
    var remember: Set<String> = []
    for repo in repos {
        var found: [(key: String, message: String, page: String)] = []
        if repo.checks == .failing { found.append(("\(repo.id) failing", "\(repo.defaultBranch) is failing", "actions")) }
        if repo.alerts.isSerious { found.append(("\(repo.id) alerts", "has a serious security alert", "security/dependabot")) }
        for item in found {
            remember.insert(item.key)
            if let seen, !seen.contains(item.key) {
                new.append(Breakage(repo: repo.id, message: item.message, url: repo.url.appending(path: item.page)))
            }
        }
        // A rebuild of a broken branch, or alerts we could not read this time, are not new breakage later.
        for (key, unsure) in [("\(repo.id) failing", repo.checks == .running), ("\(repo.id) alerts", repo.alerts == .unavailable)]
        where unsure && seen?.contains(key) == true {
            remember.insert(key)
        }
    }
    return (new, remember)
}
