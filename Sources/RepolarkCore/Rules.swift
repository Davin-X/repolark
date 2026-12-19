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

/// An inbox item put away until a date, or until what is wrong with it changes.
public struct Snooze: Codable, Sendable, Equatable {
    public var until: Date
    public var state: String
    /// The worst alert you put away. Not part of `state`, so snoozes saved without it still hold.
    public var severity: Severity?

    public init(until: Date, state: String, severity: Severity? = nil) {
        self.until = until
        self.state = state
        self.severity = severity
    }
}

public struct Row: Sendable, Identifiable {
    public enum Kind: Sendable { case broken, warning, review, pullRequest, issue }

    public let kind: Kind
    public let title: String
    public let note: String
    public let url: URL
    public let repo: String
    /// There for its security alerts, not for a failing check.
    public var isSecurity = false
    /// What is wrong, without how long it has been, so it only differs when something changes.
    public var state = ""
    /// The worst security alert behind it.
    public var severity: Severity?

    /// Set on a row that stands for several repositories; `repo` is then only the first of them.
    public var group: String?

    /// The same item after a new run or commit, unlike `id`.
    public var key: String { group ?? (kind == .issue ? url.absoluteString : "\(repo) \(title)") }

    public func snoozed(until: Date) -> Snooze { Snooze(until: until, state: state.isEmpty ? note : state, severity: severity) }

    public var id: String { url.absoluteString + title }
}

/// What the menu bar shows.
public struct Menu: Sendable {
    /// Red repositories, review requests, your stuck pull requests and other people's pull requests to yours.
    public private(set) var needsYou: [Row] = []
    /// Dependency updates with failing checks or conflicts.
    public private(set) var stuckUpdates: [Row] = []
    public private(set) var dependencyUpdates = 0
    public private(set) var updatesPassing = 0
    public private(set) var worthALook: [Row] = []
    /// Names of repositories with checks running.
    public private(set) var running: [String] = []
    public private(set) var unknownAlerts = 0
    public private(set) var incomplete = 0
    public private(set) var issuesUnavailable = false
    public private(set) var unlistedIssues = 0
    public private(set) var badge = 0
    public private(set) var snoozedCount = 0
    /// The snoozes still worth keeping. One that woke or whose item went away must not hide it again later.
    public private(set) var heldSnoozes: [String: Snooze] = [:]
    /// False when anything needs you, or part of the answer is missing.
    public private(set) var isAllClear = false
    /// One line for the top of the menu.
    public private(set) var summary = ""
    /// Everything with something to do, most urgent first.
    public var inbox: [Row] { needsYou + stuckUpdates + worthALook }

    public init(_ snapshot: Snapshot, now: Date = Date()) {
        let reviews = snapshot.inbox?.reviewRequests ?? []
        let reviewURLs = Set(reviews.map(\.url))
        let issues = snapshot.inbox?.unansweredIssues ?? []
        issuesUnavailable = snapshot.inbox?.unansweredIssues == nil
        unlistedIssues = max(0, (snapshot.inbox?.unansweredIssueCount ?? 0) - issues.count)
        var red: [Row] = []
        var pulls: [Row] = []
        for (owner, repos) in Dictionary(grouping: snapshot.repos.filter(\.isBillingBlocked), by: \.owner).sorted(by: { $0.key < $1.key }) {
            let repos = repos.sorted { $0.name < $1.name }
            let what = repos.count == 1 ? repos[0].name : "\(repos.count) repos"
            let place = owner == snapshot.account || repos.count == 1 ? "" : " in \(owner)"
            let names = repos.count == 1 ? "" : " · " + repos.map(\.name).joined(separator: ", ")
            var row = Row(kind: .broken, title: "Billing is blocking \(what)\(place)",
                          note: "Checks never ran: fix billing, not code\(names)",
                          url: repos[0].billingPage(account: snapshot.account), repo: repos[0].id, state: "billing")
            row.group = "billing \(owner)"
            red.append(row)
        }
        for repo in snapshot.repos {
            var why: [String] = []
            let failing = repo.checks == .failing && !repo.isBillingBlocked
            if failing {
                why.append(["\(repo.defaultBranch) failing", age(since: repo.failingSince, now: now)].compactMap { $0 }.joined(separator: " "))
                if !repo.failedChecks.isEmpty {
                    let more = repo.failedChecks.count - 2
                    // Labelled, because a check's name can read like a verdict ("informational").
                    let label = repo.failedChecks.count == 1 ? "check" : "checks"
                    why.append("\(label): " + repo.failedChecks.prefix(2).map(\.name).joined(separator: ", ") + (more > 0 ? " +\(more)" : ""))
                }
            }
            if repo.alerts.count > 0 { why.append(repo.alertSummary) }
            if !why.isEmpty {
                let failedRun = repo.failedChecks.compactMap(\.url).first
                let url = failing
                    ? failedRun ?? repo.url.appending(path: "actions")
                    : repo.url.appending(path: "security/dependabot")
                let isRed = failing || repo.alerts.isSerious
                let row = Row(kind: isRed ? .broken : .warning, title: repo.name,
                              note: why.joined(separator: " · "), url: url, repo: repo.id, isSecurity: !failing,
                              state: "\(failing) \(failing ? repo.failedChecks.map(\.name).sorted() : []) \(repo.alerts.count)",
                              severity: repo.alerts.worst)
                if isRed { red.append(row) } else { worthALook.append(row) }
            }
            if repo.checks == .running { running.append(repo.name) }
            if repo.alerts == .unavailable { unknownAlerts += 1 }
            if repo.isIncomplete { incomplete += 1 }
            for pr in repo.pullRequests where !reviewURLs.contains(pr.url) {
                if pr.isDependencyUpdate {
                    dependencyUpdates += 1
                    if let note = pr.trouble {
                        stuckUpdates.append(Row(kind: .warning, title: pr.label, note: note, url: pr.url, repo: pr.repo))
                    } else if pr.checks == .passing, !pr.isDraft {
                        updatesPassing += 1
                    }
                } else if !pr.isMine && repo.id.hasPrefix("\(snapshot.account)/") {
                    let from = pr.author.isEmpty ? "pull request" : "from \(pr.author)"
                    pulls.append(Row(kind: .pullRequest, title: pr.label,
                                     note: [from, pr.trouble].compactMap { $0 }.joined(separator: " · "), url: pr.url, repo: pr.repo))
                } else if pr.isMine, let note = pr.trouble {
                    pulls.append(Row(kind: .warning, title: pr.label, note: note, url: pr.url, repo: pr.repo))
                }
            }
        }
        // "Elsewhere" includes organization repositories, which are already listed above.
        let listed = Set(snapshot.repos.flatMap(\.pullRequests).map(\.url))
        for pr in snapshot.inbox?.mineElsewhere ?? [] where !listed.contains(pr.url) {
            if let note = pr.trouble {
                pulls.append(Row(kind: .warning, title: pr.label, note: note, url: pr.url, repo: pr.repo))
            }
        }
        let asked = reviews.map { Row(kind: .review, title: $0.label, note: "review requested", url: $0.url, repo: $0.repo) }
        let unanswered = issues.map { issue in
            let when = age(since: issue.created, now: now).map { "\($0) ago" } ?? (issue.created == nil ? nil : "just now")
            let note = [issue.label, issue.author.isEmpty ? nil : "by \(issue.author)", when].compactMap { $0 }.joined(separator: " · ")
            return Row(kind: .issue, title: issue.title.isEmpty ? issue.label : issue.title, note: note,
                       url: issue.url, repo: issue.repo, state: "issue \(issue.number)")
        }
        func isAwake(_ row: Row) -> Bool {
            guard let snooze = snapshot.snoozed[row.key] else { return true }
            let current = row.snoozed(until: snooze.until)
            let isWorse = snooze.severity.map { accepted in row.severity.map { $0 > accepted } ?? false } ?? false
            return snooze.until <= now || snooze.state != current.state || isWorse
        }
        let everything = red + asked + pulls + unanswered + stuckUpdates + worthALook
        let asleep = everything.filter { !isAwake($0) }
        let severities = Dictionary(asleep.map { ($0.key, $0.severity) }) { $1 }
        snoozedCount = asleep.count
        // A repository whose checks are running again has not been fixed or changed yet.
        let undecided = snapshot.repos.filter { $0.checks == .running }.flatMap { ["\($0.id) \($0.name)", "billing \($0.owner)"] }
        let held = Set(asleep.map(\.key) + undecided)
        heldSnoozes = snapshot.snoozed.filter { held.contains($0.key) && $0.value.until > now }
        // A snooze from before severity was kept takes today's, so a later rise still wakes it.
        for (key, snooze) in heldSnoozes where snooze.severity == nil { heldSnoozes[key]?.severity = severities[key] ?? nil }
        needsYou = (red + asked + pulls + unanswered).filter(isAwake)
        stuckUpdates = stuckUpdates.filter(isAwake)
        worthALook = worthALook.filter(isAwake)
        // GitHub may count more review requests or issues than it sent.
        badge = needsYou.count + max(0, (snapshot.inbox?.reviewRequestCount ?? 0) - reviews.count) + unlistedIssues
        isAllClear = badge == 0 && stuckUpdates.isEmpty && worthALook.isEmpty
            && snapshot.inbox != nil && !issuesUnavailable && unknownAlerts == 0 && incomplete == 0
        let repos = "\(snapshot.repos.count) repo\(snapshot.repos.count == 1 ? "" : "s")"
        summary = badge > 0 ? "\(badge) need\(badge == 1 ? "s" : "") you · \(repos)" : repos
    }

}

extension Snapshot {
    /// Preserve unknown dates so an undated PR never inherits its repository's age.
    public var itemDates: [URL: Date?] {
        var dates: [URL: Date?] = [:]
        for issue in inbox?.unansweredIssues ?? [] {
            dates.updateValue(issue.created, forKey: issue.url)
        }
        // Match pullRequest(at:) precedence when the same PR appears in multiple sources.
        for pr in inbox?.mineElsewhere ?? [] { dates.updateValue(pr.updated, forKey: pr.url) }
        for pr in inbox?.reviewRequests ?? [] { dates.updateValue(pr.updated, forKey: pr.url) }
        for repo in repos {
            for pr in repo.pullRequests { dates.updateValue(pr.updated, forKey: pr.url) }
        }
        return dates
    }

    /// Wherever it came from: your repositories, a review request or your work elsewhere.
    public func pullRequest(at url: URL) -> PullRequest? {
        (repos.flatMap(\.pullRequests) + (inbox?.reviewRequests ?? []) + (inbox?.mineElsewhere ?? []))
            .first { $0.url == url }
    }

    public func issue(at url: URL) -> Issue? {
        inbox?.unansweredIssues?.first { $0.url == url }
    }
}

extension PullRequest {
    /// What is wrong with it, if anything.
    public var trouble: String? {
        if hasConflicts { "conflicts" }
        else if checks == .failing { "checks failing" }
        else if changesRequested { "changes requested" }
        else { nil }
    }
}

extension Repo {
    /// GitHub counts more alerts than it has sent, so a worse one may be among the rest.
    public var hasUnreadAlerts: Bool { advisories.count < alerts.count }

    public var alertSummary: String { alerts.summary + (hasUnreadAlerts ? " (not all read)" : "") }
}

extension Alerts {
    /// "2 security alerts · highest: high"
    public var summary: String {
        guard case .open(let count, let worst) = self else { return "Unavailable" }
        let highest = worst.map { " · highest: \($0)" } ?? ""
        return "\(count) security alert\(count == 1 ? "" : "s")\(highest)"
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
    /// Marks the checks GitHub never ran, from what is known about why each one failed.
    public func explained(by reasons: [String: FailureReason]) -> Snapshot {
        var result = self
        for repo in result.repos.indices {
            for check in result.repos[repo].checkRuns.indices {
                let id = result.repos[repo].checkRuns[check].id
                result.repos[repo].checkRuns[check].isBillingBlocked = id.flatMap { reasons[$0] }?.isBillingBlock ?? false
            }
        }
        return result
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
            if var issues = inbox.unansweredIssues {
                let issuesBefore = issues.count
                issues.removeAll { muted.contains($0.repo) }
                inbox.unansweredIssueCount -= issuesBefore - issues.count
                inbox.unansweredIssues = issues
            }
            kept.inbox = inbox
        }
        return kept
    }
}

/// The dashboard's sidebar.
public enum RepoFilter: String, CaseIterable, Codable, Sendable {
    case inbox, reviews, broken, dependencyUpdates, withPullRequests, releases, healthy, all, muted

    func includes(_ repo: Repo) -> Bool {
        switch self {
        case .all, .muted: true
        case .reviews: false
        case .inbox: repo.state == .broken || repo.state == .check
        case .broken: repo.state == .broken
        case .dependencyUpdates: repo.pullRequests.contains { $0.isDependencyUpdate }
        case .withPullRequests: !repo.pullRequests.isEmpty
        case .releases: repo.latestRelease != nil
        case .healthy: repo.state == .healthy
        }
    }
}

extension Snapshot {
    /// Most urgent first, then by name. Muted repositories appear only under All and Muted.
    public func repos(_ filter: RepoFilter, muted: Set<String> = [], matching search: String = "") -> [Repo] {
        repos.filter { repo in
            let shown = switch filter {
            case .all: true
            case .muted: muted.contains(repo.id)
            default: !muted.contains(repo.id)
            }
            return shown && filter.includes(repo) && (search.isEmpty || repo.name.localizedCaseInsensitiveContains(search))
        }
        .sorted { ($0.state.rawValue, $0.name.lowercased()) < ($1.state.rawValue, $1.name.lowercased()) }
    }

    /// For the two pull request lists: each repository with only its matching pull requests, the latest activity first.
    /// GitHub already sorts them within each one.
    public func pullRequestRepos(_ filter: RepoFilter, muted: Set<String> = [], matching search: String = "") -> [Repo] {
        repos.filter { !muted.contains($0.id) }.map { repo in
            var kept = repo
            kept.pullRequests.removeAll { pr in
                (filter == .dependencyUpdates && !pr.isDependencyUpdate)
                    || !(search.isEmpty || ["#\(pr.number)", pr.title, pr.repo, pr.author].contains { $0.localizedCaseInsensitiveContains(search) })
            }
            // Nobody knows whether the ones not loaded would match.
            // shortcut: dependency updates come from the 20 latest pull requests of each repository, ask GitHub for them separately if someone misses older ones.
            if filter == .dependencyUpdates || !search.isEmpty { kept.unlistedPullRequests = 0 }
            return kept
        }
        .filter { !$0.pullRequests.isEmpty }
        .sorted { ($0.pullRequests[0].updated ?? .distantPast) > ($1.pullRequests[0].updated ?? .distantPast) }
    }

    /// An ignored check no longer turns its repository red. `ignored` is check names by "owner/name".
    // shortcut: default branch only; pull request checks still count ignored ones.
    public func ignoring(_ ignored: [String: Set<String>]) -> Snapshot {
        var result = self
        for index in result.repos.indices {
            var repo = result.repos[index]
            guard let names = ignored[repo.id], !names.isEmpty else { continue }
            for check in repo.checkRuns.indices {
                repo.checkRuns[check].isIgnored = names.contains(repo.checkRuns[check].name)
            }
            // With checks missing from the list, one of those could be what is failing.
            if repo.checks == .failing, repo.hasAllChecks, repo.failedChecks.isEmpty,
               repo.checkRuns.contains(where: { $0.isIgnored && $0.state == .failing }) {
                let others = repo.checkRuns.filter { !$0.isIgnored }.map(\.state)
                repo.checks = others.contains(.running) ? .running : others.contains(.passing) ? .passing : .none
            }
            result.repos[index] = repo
        }
        return result
    }
}

public struct Breakage: Sendable, Equatable {
    public let repo: String
    public let message: String
    public let url: URL
}

/// What broke since `seen`, and what to remember. The first run (`seen` is nil) only remembers.
/// `reviews` and `issues` are nil when they could not be fetched.
public func news(in repos: [Repo], reviews: [PullRequest]? = nil, issues: [Issue]? = nil, since seen: Set<String>?, muted: Set<String> = [], account: String? = nil)
    -> (new: [Breakage], remember: Set<String>) {
    var new: [Breakage] = []
    var remember: Set<String> = []
    let blocked = "GitHub did not run the checks: fix billing, not the code"
    for repo in repos {
        var found: [(key: String, message: String, page: String)] = []
        if repo.checks == .failing, !repo.isBillingBlocked { found.append(("\(repo.id) failing", "\(repo.defaultBranch) is failing", "actions")) }
        if repo.alerts.isSerious { found.append(("\(repo.id) alerts", "has a serious security alert", "security/dependabot")) }
        // By number, so a new serious alert is heard of while older ones are still open.
        let known = "\(repo.id) alert "
        let serious = Set(repo.advisories.filter { ($0.severity ?? .low) >= .high }.compactMap(\.number).map { "\(known)\($0)" })
        remember.formUnion(serious)
        // With nothing numbered in `seen` there is nothing to compare with, as after an update of the app.
        if let seen, seen.contains("\(repo.id) alerts"), seen.contains(where: { $0.hasPrefix(known) }), !serious.isSubset(of: seen) {
            new.append(Breakage(repo: repo.id, message: "has another serious security alert", url: repo.url.appending(path: "security/dependabot")))
        }
        // Not all read this time: what was known stays known.
        if repo.alerts == .unavailable || repo.hasUnreadAlerts {
            remember.formUnion(seen?.filter { $0.hasPrefix(known) } ?? [])
        }
        for item in found {
            remember.insert(item.key)
            if let seen, !seen.contains(item.key) {
                new.append(Breakage(repo: repo.id, message: item.message, url: repo.url.appending(path: item.page)))
            }
        }
        // Said once for all of an owner's repositories, by the first one you have not muted.
        let billing = "billing \(repo.owner)"
        if repo.isBillingBlocked {
            remember.insert(billing)
            if let seen, !seen.contains(billing), !muted.contains(repo.id), !new.contains(where: { $0.repo.hasPrefix("\(repo.owner)/") && $0.message == blocked }) {
                new.append(Breakage(repo: repo.id, message: blocked, url: repo.billingPage(account: account)))
            }
        } else if repo.checks == .running || repo.isIncomplete, seen?.contains(billing) == true {
            remember.insert(billing)
        }
        // A rebuild of a broken branch, or alerts we could not read this time, are not new breakage later.
        for (key, unsure) in [("\(repo.id) failing", repo.checks == .running || repo.isIncomplete),
                              ("\(repo.id) alerts", repo.alerts == .unavailable || repo.hasUnreadAlerts)]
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
    // "issues" marks that unanswered issues were looked at before, so ones already open are not announced.
    let watchedIssues = seen?.contains("issues") == true
    if let issues {
        remember.insert("issues")
        for issue in issues {
            let key = "issue \(issue.url.absoluteString)"
            remember.insert(key)
            if watchedIssues, seen?.contains(key) == false {
                let title = issue.title.isEmpty ? "#\(issue.number)" : "#\(issue.number) \(issue.title)"
                new.append(Breakage(repo: issue.repo, message: "unanswered issue: \(title)", url: issue.url))
            }
        }
    } else {
        remember.formUnion(seen?.filter { $0 == "issues" || $0.hasPrefix("issue ") } ?? [])
    }
    return (new, remember)
}

/// How much of GitHub's hourly allowance is left, and when it fills up again.
public struct RateLimit: Sendable {
    public var remaining: Int
    public var reset: Date

    public init(remaining: Int, reset: Date) {
        self.remaining = remaining
        self.reset = reset
    }

    /// Time to leave out everything that can wait.
    public func isLow(now: Date = Date()) -> Bool { remaining < 1000 && reset > now }
}

public let refreshChoices = [1, 5, 15]

/// Seconds until the next refresh: sooner while something is building, later when the allowance runs low.
public func refreshDelay(_ repos: [Repo], limit: RateLimit?, minutes: Int = 5, now: Date = Date()) -> TimeInterval {
    // A missing or hand-edited setting must not mean "no wait".
    let interval = TimeInterval(refreshChoices.contains(minutes) ? minutes : 5) * 60
    // A build that never finishes must not keep us hurrying all day.
    let building = repos.contains {
        $0.checks == .running && now.timeIntervalSince($0.lastCommitDate ?? now) < 3600
    }
    guard let limit, limit.isLow(now: now) else { return building ? 60 : interval }
    // A short interval must not drain what is left. Nearly nothing left: wait until it fills up.
    let slow = max(300, interval)
    return limit.remaining < 200 ? max(slow, limit.reset.timeIntervalSince(now) + 5) : slow
}

/// The overview's breakdown of repositories.
public enum Health: CaseIterable, Sendable {
    case broken, attention, pullRequests, running, healthy, noChecks, unknown
}

extension Snapshot {
    /// How many repositories of each kind, leaving out empty kinds. Only a known healthy one counts as healthy.
    public var health: [(health: Health, count: Int)] {
        let kinds = repos.map { repo -> Health in
            switch repo.state {
            case .broken: .broken
            case .check: .attention
            case .pullRequestsOpen: .pullRequests
            case .healthy: .healthy
            case .running: .running
            case .noChecks: .noChecks
            case .incomplete, .alertsUnknown: .unknown
            }
        }
        return Health.allCases.compactMap { health in
            let count = kinds.filter { $0 == health }.count
            return count > 0 ? (health, count) : nil
        }
    }
}
