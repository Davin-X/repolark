import Foundation

// What every service (GitHub, GitLab, Bitbucket) is translated into.

public enum CheckState: Sendable {
    case none, passing, failing, running
}

public enum Severity: Int, Codable, Sendable, Comparable {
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

    public var worst: Severity? {
        if case .open(_, let worst) = self { worst } else { nil }
    }

    public var isSerious: Bool { worst.map { $0 >= .high } ?? false }
}

/// One security alert.
public struct Advisory: Sendable, Equatable {
    public var package: String
    public var summary: String
    public var severity: Severity?
    /// nil when no fixed version exists.
    public var fixedIn: String?
    /// "NPM", "PIP"…: the same name in two of these is two packages.
    public var ecosystem: String?
    public var created: Date?
    /// The alert's number in its repository.
    public var number: Int?

    public init(package: String, summary: String, severity: Severity? = nil, fixedIn: String? = nil, ecosystem: String? = nil, number: Int? = nil, created: Date? = nil) {
        self.created = created
        self.number = number
        self.ecosystem = ecosystem
        self.package = package
        self.summary = summary
        self.severity = severity
        self.fixedIn = fixedIn
    }
}

/// A package with open alerts: one update usually clears all of them.
public struct RiskyPackage: Sendable, Equatable {
    public var name: String
    public var count: Int
    public var worst: Severity?
    /// What the worst alert says.
    public var summary: String
    /// The version that clears every alert; nil when any of them has no fix.
    public var fixedIn: String?
    /// How many of the alerts have a fixed version.
    public var fixable: Int
    public var ecosystem: String?

    fileprivate static func key(_ advisory: Advisory) -> String { "\(advisory.ecosystem ?? "") \(advisory.package)" }

    /// Worst first, then the ones with the most alerts.
    fileprivate static func ranked(_ advisories: [Advisory]) -> [RiskyPackage] {
        Dictionary(grouping: advisories, by: key).values.map { found in
            let worst = found.max { ($0.severity?.rawValue ?? -1) < ($1.severity?.rawValue ?? -1) }!
            let fixes = found.compactMap(\.fixedIn)
            // shortcut: the highest fixed version can be a major upgrade for one repository, compare per major version if that misleads.
            return RiskyPackage(name: worst.package, count: found.count, worst: worst.severity, summary: worst.summary,
                                fixedIn: fixes.count == found.count
                                    ? fixes.max { $0.compare($1, options: .numeric) == .orderedAscending } : nil,
                                fixable: fixes.count, ecosystem: worst.ecosystem)
        }
        .sorted { (-($0.worst?.rawValue ?? -1), -$0.count, $0.name, $0.ecosystem ?? "") < (-($1.worst?.rawValue ?? -1), -$1.count, $1.name, $1.ecosystem ?? "") }
    }

    public var fixNote: String {
        if let fixedIn { "Fix: update to \(fixedIn)" }
        else if fixable == 0 { "No fix available" }
        else { "Fix available for \(fixable) of \(count) alerts" }
    }
}

/// Why a check failed.
public struct FailureReason: Sendable, Equatable {
    public var step: String?
    public var messages: [String]

    public init(step: String? = nil, messages: [String] = []) {
        self.step = step
        self.messages = messages
    }

    /// GitHub never started the job because of a payment or spending limit problem: nothing to fix in the code.
    var isBillingBlock: Bool {
        step == nil && messages.contains { $0.hasPrefix("The job was not started because recent account payments have failed") }
    }
}

public struct Release: Sendable, Equatable {
    public struct File: Sendable, Equatable {
        public var name: String
        public var downloads: Int

        public init(name: String, downloads: Int) {
            self.name = name
            self.downloads = downloads
        }

        /// A checksum or signature: fetched along with the app, so counting it counts the download twice.
        var isChecksum: Bool {
            let name = name.lowercased()
            return ["sha1sums", "sha256sums", "sha512sums", "checksums"].contains { name.contains($0) }
                || [".sha1", ".sha256", ".sha512", ".md5", ".sig", ".asc"].contains { name.hasSuffix($0) }
        }
    }

    public var tag: String
    /// The release's own download page.
    public var url: URL
    public var date: Date?
    public var isPrerelease: Bool
    /// Uploaded files only: GitHub does not count the source code archives.
    public var files: [File]

    public init(tag: String, url: URL, date: Date? = nil, isPrerelease: Bool = false, files: [File] = []) {
        self.tag = tag
        self.url = url
        self.date = date
        self.isPrerelease = isPrerelease
        self.files = files
    }

    /// The files people download for themselves.
    public var downloadFiles: [File] { files.filter { !$0.isChecksum } }
    public var downloads: Int { downloadFiles.reduce(0) { $0 + $1.downloads } }
}

/// The newest releases of one repository.
public struct ReleaseHistory: Sendable, Equatable {
    /// Can be more than were fetched.
    public var total: Int
    public var recent: [Release]

    public init(total: Int, recent: [Release]) {
        self.total = total
        self.recent = recent
    }

    public var downloads: Int { recent.reduce(0) { $0 + $1.downloads } }
}

/// One check on the default branch.
public struct Check: Sendable, Equatable {
    public var name: String
    /// The service's id, used to ask why it failed.
    public var id: String?
    /// The run's own page, when the service gives one.
    public var url: URL?
    public var state: CheckState
    /// You said this one must not turn the repository red.
    public var isIgnored: Bool
    public var isBillingBlocked = false

    public init(name: String, id: String? = nil, url: URL? = nil, state: CheckState = .failing, isIgnored: Bool = false) {
        self.name = name
        self.id = id
        self.url = url
        self.state = state
        self.isIgnored = isIgnored
    }
}

/// Asked for when you open a pull request.
public struct ChangeSize: Equatable, Sendable {
    public var additions: Int
    public var deletions: Int
    public var failedChecks: [Check]? = nil
    public var files: Int

    public init(additions: Int, deletions: Int, files: Int) {
        self.additions = additions
        self.deletions = deletions
        self.files = files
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
    public var author: String
    public var isDraft: Bool
    public var isApproved: Bool
    public var updated: Date?
    /// The branch it brings in and the one it goes into.
    public var branch: String
    public var base: String

    public init(repo: String, number: Int, url: URL, isMine: Bool = false, isDependencyUpdate: Bool = false,
                checks: CheckState = .none, hasConflicts: Bool = false, changesRequested: Bool = false,
                title: String = "", author: String = "", isDraft: Bool = false, isApproved: Bool = false,
                updated: Date? = nil, branch: String = "", base: String = "") {
        self.isDraft = isDraft
        self.isApproved = isApproved
        self.updated = updated
        self.branch = branch
        self.base = base
        self.author = author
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

    public var label: String { "\(repo.split(separator: "/").last ?? "") #\(number)" }
}

public struct Repo: Sendable {
    /// "owner/name"
    public var id: String
    public var url: URL
    public var defaultBranch: String
    public var checks: CheckState
    public var alertProblem: String?
    /// Turned off in the repository's settings, which is a choice rather than a failed read.
    public var alertsDisabled = false
    public var alerts: Alerts
    public var pullRequests: [PullRequest]
    /// Open ones beyond those listed.
    public var unlistedPullRequests: Int
    public var checkRuns: [Check]
    public var advisories: [Advisory]
    /// Without its files; those are asked for when you open the repository.
    public var latestRelease: Release?
    /// False when the service did not send every check.
    public var hasAllChecks: Bool
    public var lastCommit: String?
    public var lastCommitDate: Date?
    /// When the default branch was first seen failing; starts as the date of its latest commit.
    public var failingSince: Date?
    /// The service refused part of the answer, so this repository must not be called healthy.
    public var isIncomplete: Bool
    public var stars: Int?
    public var forks: Int?

    public init(id: String, url: URL, defaultBranch: String = "main", checks: CheckState = .none,
                alerts: Alerts = .unavailable, pullRequests: [PullRequest] = [], checkRuns: [Check] = [],
                hasAllChecks: Bool = true, lastCommit: String? = nil, lastCommitDate: Date? = nil,
                failingSince: Date? = nil, isIncomplete: Bool = false, advisories: [Advisory] = [], latestRelease: Release? = nil, unlistedPullRequests: Int = 0, stars: Int? = nil, forks: Int? = nil) {
        self.stars = stars
        self.forks = forks
        self.unlistedPullRequests = unlistedPullRequests
        self.latestRelease = latestRelease
        self.advisories = advisories
        self.checkRuns = checkRuns
        self.hasAllChecks = hasAllChecks
        self.lastCommit = lastCommit
        self.lastCommitDate = lastCommitDate
        self.failingSince = failingSince
        self.isIncomplete = isIncomplete
        self.id = id
        self.url = url
        self.defaultBranch = defaultBranch
        self.checks = checks
        self.alerts = alerts
        self.pullRequests = pullRequests
    }

    public var name: String { String(id.split(separator: "/").last ?? "") }
    public var failedChecks: [Check] { checkRuns.filter { $0.state == .failing && !$0.isIgnored } }

    /// Red only because GitHub would not run it. One check that failed on its own, or one we could not see, makes it an ordinary failure.
    public var isBillingBlocked: Bool {
        checks == .failing && hasAllChecks && !failedChecks.isEmpty && failedChecks.allSatisfy(\.isBillingBlocked)
    }
    public var owner: String { String(id.prefix { $0 != "/" }) }
    /// Where the owner's payment and spending limit are set. `account` is who is signed in.
    public func billingPage(account: String?) -> URL {
        URL(string: "https://github.com/\(owner == account ? "settings/billing" : "organizations/\(owner)/settings/billing")")!
    }

    public var riskyPackages: [RiskyPackage] { RiskyPackage.ranked(advisories) }
}

/// One vulnerable package that several repositories use.
public struct SharedPackage: Sendable, Equatable {
    public var package: RiskyPackage
    /// "owner/name"
    public var repos: [String]
}

extension Snapshot {
    /// The update that helps the most repositories first. Pass `visible`, so muted ones stay out.
    public var sharedPackages: [SharedPackage] {
        var users: [String: [String]] = [:]
        for repo in repos {
            for key in Set(repo.advisories.map(RiskyPackage.key)) { users[key, default: []].append(repo.id) }
        }
        let shared = repos.flatMap(\.advisories).filter { users[RiskyPackage.key($0), default: []].count > 1 }
        return RiskyPackage.ranked(shared).enumerated().map { rank, package in
            (rank, SharedPackage(package: package, repos: users["\(package.ecosystem ?? "") \(package.name)", default: []].sorted()))
        }
        .sorted { (-$0.1.repos.count, $0.0) < (-$1.1.repos.count, $1.0) }
        .map(\.1)
    }
}

/// An open issue written by someone else with no comments yet.
public struct Issue: Sendable, Equatable {
    /// "owner/name"
    public var repo: String
    public var number: Int
    public var title: String
    public var url: URL
    public var author: String
    public var created: Date?

    public init(repo: String, number: Int, title: String, url: URL, author: String = "", created: Date? = nil) {
        self.repo = repo
        self.number = number
        self.title = title
        self.url = url
        self.author = author
        self.created = created
    }

    public var label: String { "\(repo.split(separator: "/").last ?? "") #\(number)" }
}

/// Pull requests outside your own repositories, plus unanswered issues on yours.
public struct Inbox: Sendable {
    public var reviewRequests: [PullRequest]
    /// The service's total, which can be more than the requests fetched.
    public var reviewRequestCount: Int
    public var mineElsewhere: [PullRequest]
    /// nil when issues could not be read; never treat this as zero.
    public var unansweredIssues: [Issue]?
    /// The service's total, which can be more than the issues fetched.
    public var unansweredIssueCount: Int

    public init(reviewRequests: [PullRequest] = [], reviewRequestCount: Int? = nil, mineElsewhere: [PullRequest] = [],
                unansweredIssues: [Issue]? = [], unansweredIssueCount: Int? = nil) {
        self.reviewRequests = reviewRequests
        self.reviewRequestCount = reviewRequestCount ?? reviewRequests.count
        self.mineElsewhere = mineElsewhere
        self.unansweredIssues = unansweredIssues
        self.unansweredIssueCount = unansweredIssueCount ?? unansweredIssues?.count ?? 0
    }
}

/// Everything one refresh returned.
public struct Snapshot: Sendable {
    /// Inbox items put away for a while, by `Row.key`.
    public var snoozed: [String: Snooze] = [:]
    public var account: String
    public var repos: [Repo]
    /// nil when it could not be fetched.
    public var inbox: Inbox?
    public var sourceErrors: [String: String] = [:]
    public var avatar: URL?

    public init(account: String, repos: [Repo], inbox: Inbox?, avatar: URL? = nil) {
        self.avatar = avatar
        self.account = account
        self.repos = repos
        self.inbox = inbox
    }
}
