import Foundation

// What every service (GitHub, GitLab, Bitbucket) is translated into.

public enum CheckState: Sendable {
    case none, passing, failing, running
}

public enum Severity: Int, Sendable, Comparable {
    case low, moderate, high, critical

    public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
}

public enum Alerts: Sendable, Equatable {
    /// Turned off, not permitted or not supported. Never treat this as zero.
    case unavailable
    case open(count: Int, worst: Severity?)

    public static let zero = Alerts.open(count: 0, worst: nil)

    public var count: Int {
        if case .open(let count, _) = self { count } else { 0 }
    }

    public var isSerious: Bool {
        if case .open(_, let worst?) = self { worst >= .high } else { false }
    }
}

public struct PullRequest: Sendable {
    /// "owner/name"
    public var repo: String
    public var number: Int
    public var url: URL
    public var isMine: Bool
    public var isDependencyUpdate: Bool
    public var checks: CheckState
    public var hasConflicts: Bool
    public var changesRequested: Bool
    public var title: String

    public init(repo: String, number: Int, url: URL, isMine: Bool = false, isDependencyUpdate: Bool = false,
                checks: CheckState = .none, hasConflicts: Bool = false, changesRequested: Bool = false,
                title: String = "") {
        self.repo = repo
        self.number = number
        self.url = url
        self.isMine = isMine
        self.isDependencyUpdate = isDependencyUpdate
        self.checks = checks
        self.hasConflicts = hasConflicts
        self.changesRequested = changesRequested
        self.title = title
    }

    var label: String { "\(repo.split(separator: "/").last ?? "") #\(number)" }
}

public struct Repo: Sendable {
    /// "owner/name"
    public var id: String
    public var url: URL
    public var defaultBranch: String
    public var checks: CheckState
    public var alerts: Alerts
    public var pullRequests: [PullRequest]

    public init(id: String, url: URL, defaultBranch: String = "main", checks: CheckState = .none,
                alerts: Alerts = .unavailable, pullRequests: [PullRequest] = []) {
        self.id = id
        self.url = url
        self.defaultBranch = defaultBranch
        self.checks = checks
        self.alerts = alerts
        self.pullRequests = pullRequests
    }

    public var name: String { String(id.split(separator: "/").last ?? "") }
}

/// Pull requests outside your own repositories.
public struct Inbox: Sendable {
    public var reviewRequests: [PullRequest]
    /// The service's total, which can be more than the requests fetched.
    public var reviewRequestCount: Int
    public var mineElsewhere: [PullRequest]

    public init(reviewRequests: [PullRequest] = [], reviewRequestCount: Int? = nil, mineElsewhere: [PullRequest] = []) {
        self.reviewRequests = reviewRequests
        self.reviewRequestCount = reviewRequestCount ?? reviewRequests.count
        self.mineElsewhere = mineElsewhere
    }
}

/// Everything one refresh returned.
public struct Snapshot: Sendable {
    public var account: String
    public var repos: [Repo]
    /// nil when it could not be fetched.
    public var inbox: Inbox?
    public var avatar: URL?

    public init(account: String, repos: [Repo], inbox: Inbox?, avatar: URL? = nil) {
        self.avatar = avatar
        self.account = account
        self.repos = repos
        self.inbox = inbox
    }
}
