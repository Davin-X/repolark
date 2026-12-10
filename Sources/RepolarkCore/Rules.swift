import Foundation

/// In order of urgency.
public enum RepoState: Int, Sendable {
    case broken, check, pullRequestsOpen, running, incomplete, healthy, alertsUnknown, noChecks
}

extension Repo {
    public var state: RepoState {
        if checks == .failing || alerts.isSerious { return .broken }
        if alerts.count > 0 || pullRequests.contains(where: { $0.hasConflicts || $0.checks == .failing }) { return .check }
        if !pullRequests.isEmpty { return .pullRequestsOpen }
        if isIncomplete { return .incomplete }
        switch checks {
        case .running: return .running
        case .passing: return alerts == .unavailable ? .alertsUnknown : .healthy
        case .failing, .none: return .noChecks
        }
    }
}

public struct Row: Sendable, Identifiable {
    public enum Kind: Sendable { case broken, warning, review, pullRequest }

    public let kind: Kind
    public let title: String
    public let note: String
    public let url: URL
    public let repo: String

    public var id: String { url.absoluteString + title }
}

/// What the menu bar shows.
public struct Menu: Sendable {
    /// Red repositories, review requests, your stuck pull requests and other people's pull requests to yours.
    public private(set) var needsYou: [Row] = []
    /// Dependency updates with failing checks or conflicts.
    public private(set) var stuckUpdates: [Row] = []
    public private(set) var dependencyUpdates = 0
    public private(set) var updatesReady = 0
    public private(set) var worthALook: [Row] = []
    /// Names of repositories with checks running.
    public private(set) var running: [String] = []
    public private(set) var unknownAlerts = 0
    public private(set) var incomplete = 0
    public private(set) var badge = 0
    /// False when anything needs you, or part of the answer is missing.
    public private(set) var isAllClear = false
    /// One line for the top of the menu.
    public private(set) var summary = ""

    public init(_ snapshot: Snapshot, now: Date = Date()) {
        let reviews = snapshot.inbox?.reviewRequests ?? []
        let reviewURLs = Set(reviews.map(\.url))
        var red: [Row] = []
        var pulls: [Row] = []
        for repo in snapshot.repos {
            var why: [String] = []
            if repo.checks == .failing {
                why.append(["\(repo.defaultBranch) failing", age(since: repo.failingSince, now: now)].compactMap { $0 }.joined(separator: " "))
                if !repo.failedChecks.isEmpty {
                    let more = repo.failedChecks.count - 2
                    why.append(repo.failedChecks.prefix(2).map(\.name).joined(separator: ", ") + (more > 0 ? " +\(more)" : ""))
                }
            }
            if case .open(let count, let worst) = repo.alerts, count > 0 {
                let serious = repo.alerts.isSerious ? ", \(worst == .critical ? "critical" : "high")" : ""
                why.append("\(count) alert\(count == 1 ? "" : "s")\(serious)")
            }
            if !why.isEmpty {
                let failedRun = repo.failedChecks.compactMap(\.url).first
                let url = repo.checks == .failing
                    ? failedRun ?? repo.url.appending(path: "actions")
                    : repo.url.appending(path: "security/dependabot")
                let row = Row(kind: repo.state == .broken ? .broken : .warning, title: repo.name,
                              note: why.joined(separator: " · "), url: url, repo: repo.id)
                if repo.state == .broken { red.append(row) } else { worthALook.append(row) }
            }
            if repo.checks == .running { running.append(repo.name) }
            if repo.alerts == .unavailable { unknownAlerts += 1 }
            if repo.isIncomplete { incomplete += 1 }
            for pr in repo.pullRequests where !reviewURLs.contains(pr.url) {
                if pr.isDependencyUpdate {
                    dependencyUpdates += 1
                    if let note = trouble(pr) {
                        stuckUpdates.append(Row(kind: .warning, title: pr.label, note: note, url: pr.url, repo: pr.repo))
                    } else if pr.checks != .running {
                        updatesReady += 1
                    }
                } else if !pr.isMine {
                    let from = pr.author.isEmpty ? "pull request" : "from \(pr.author)"
                    pulls.append(Row(kind: .pullRequest, title: pr.label,
                                     note: [from, trouble(pr)].compactMap { $0 }.joined(separator: " · "), url: pr.url, repo: pr.repo))
                } else if let note = trouble(pr) {
                    pulls.append(Row(kind: .warning, title: pr.label, note: note, url: pr.url, repo: pr.repo))
                }
            }
        }
        for pr in snapshot.inbox?.mineElsewhere ?? [] {
            if let note = trouble(pr) {
                pulls.append(Row(kind: .warning, title: pr.label, note: note, url: pr.url, repo: pr.repo))
            }
        }
        let asked = reviews.map { Row(kind: .review, title: $0.label, note: "review requested", url: $0.url, repo: $0.repo) }
        needsYou = red + asked + pulls
        // GitHub may count more review requests than it sent.
        badge = needsYou.count + max(0, (snapshot.inbox?.reviewRequestCount ?? 0) - reviews.count)
        isAllClear = badge == 0 && stuckUpdates.isEmpty && worthALook.isEmpty
            && snapshot.inbox != nil && unknownAlerts == 0 && incomplete == 0
        let repos = "\(snapshot.repos.count) repo\(snapshot.repos.count == 1 ? "" : "s")"
        summary = badge > 0 ? "\(badge) need\(badge == 1 ? "s" : "") you · \(repos)" : repos
    }

    private func trouble(_ pr: PullRequest) -> String? {
        if pr.hasConflicts { "conflicts" }
        else if pr.checks == .failing { "checks failing" }
        else if pr.changesRequested { "changes requested" }
        else { nil }
    }
}

/// "3 days", or nil under an hour.
func age(since: Date?, now: Date) -> String? {
    guard let since else { return nil }
    let hours = Int(now.timeIntervalSince(since) / 3600)
    if hours >= 24 { return "\(hours / 24) day\(hours / 24 == 1 ? "" : "s")" }
    if hours >= 1 { return "\(hours) hour\(hours == 1 ? "" : "s")" }
    return nil
}

extension Snapshot {
    /// Keeps the first date each branch was seen failing, so a new commit does not reset it.
    public func remembering(_ since: [String: Date], now: Date = Date()) -> (snapshot: Snapshot, since: [String: Date]) {
        var snapshot = self
        var kept: [String: Date] = [:]
        for (index, repo) in repos.enumerated() {
            if repo.checks == .failing {
                let first = since[repo.id] ?? repo.failingSince ?? now
                snapshot.repos[index].failingSince = first
                kept[repo.id] = first
            } else if repo.checks == .running || repo.isIncomplete {
                kept[repo.id] = since[repo.id]
            }
        }
        return (snapshot, kept)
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
/// `reviews` is nil when review requests could not be fetched.
public func news(in repos: [Repo], reviews: [PullRequest]? = nil, since seen: Set<String>?)
    -> (new: [Breakage], remember: Set<String>) {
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
        for (key, unsure) in [("\(repo.id) failing", repo.checks == .running || repo.isIncomplete),
                              ("\(repo.id) alerts", repo.alerts == .unavailable)]
        where unsure && seen?.contains(key) == true {
            remember.insert(key)
        }
    }
    // "reviews" marks that requests were looked at before, so ones that were already open are not announced.
    let watched = seen?.contains("reviews") == true
    if let reviews {
        remember.insert("reviews")
        for pr in reviews {
            let key = "review \(pr.url.absoluteString)"
            remember.insert(key)
            if watched, seen?.contains(key) == false {
                new.append(Breakage(repo: pr.repo, message: "#\(pr.number) wants your review", url: pr.url))
            }
        }
    } else {
        remember.formUnion(seen?.filter { $0 == "reviews" || $0.hasPrefix("review ") } ?? [])
    }
    return (new, remember)
}
