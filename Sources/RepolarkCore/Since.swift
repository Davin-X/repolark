import Foundation

/// What a repository looked like the last time you looked. nil means not known yet.
public struct Mark: Codable, Equatable, Sendable {
    public var failing: Bool?
    public var alerts: Int?
    /// "" when it had no release.
    public var release: String?
    public var downloads: Int?

    public init(failing: Bool? = nil, alerts: Int? = nil, release: String? = nil, downloads: Int? = nil) {
        self.failing = failing
        self.alerts = alerts
        self.release = release
        self.downloads = downloads
    }

    /// The repository now. What cannot be told this time (a rebuild, unreadable alerts) stays as it was.
    init(_ repo: Repo, downloads: Int?, old: Mark?) {
        failing = repo.checks == .failing ? true : repo.checks == .passing && !repo.isIncomplete ? false : old?.failing
        if case .open(let count, _) = repo.alerts { alerts = count } else { alerts = old?.alerts }
        release = repo.latestRelease?.tag ?? (repo.isIncomplete ? old?.release : "")
        self.downloads = downloads ?? old?.downloads
    }
}

public struct Change: Equatable, Sendable, Identifiable {
    /// In the order they are listed.
    public enum Kind: Int, Sendable { case broke, newAlerts, fixed, fewerAlerts, release, downloads }

    public let repo: String
    public let kind: Kind
    public let message: String

    public var id: String { "\(repo) \(kind.rawValue)" }
    public var name: String { String(repo.split(separator: "/").last ?? "") }
}

/// What is different from `marks`. `downloads` is the total by "owner/name".
public func changes(in repos: [Repo], downloads: [String: Int], since marks: [String: Mark]) -> [Change] {
    var found: [Change] = []
    for repo in repos {
        guard let old = marks[repo.id] else { continue }
        let new = Mark(repo, downloads: downloads[repo.id], old: old)
        func add(_ kind: Change.Kind, _ message: String) {
            found.append(Change(repo: repo.id, kind: kind, message: message))
        }
        func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        if old.failing == false && new.failing == true { add(.broke, "\(repo.defaultBranch) started failing") }
        if old.failing == true && new.failing == false { add(.fixed, "\(repo.defaultBranch) is passing again") }
        if let before = old.alerts, let now = new.alerts, now != before {
            if now > before { add(.newAlerts, count(now - before, "new security alert")) }
            else { add(.fewerAlerts, "\(count(before - now, "security alert")) closed") }
        }
        if let before = old.release, let now = new.release, now != before, !now.isEmpty { add(.release, "released \(now)") }
        if let before = old.downloads, let now = new.downloads, now > before {
            add(.downloads, count(now - before, "new download"))
        }
    }
    return found.sorted { ($0.kind.rawValue, $0.repo) < ($1.kind.rawValue, $1.repo) }
}

/// What to compare with next time, once you have seen everything.
public func marks(of repos: [Repo], downloads: [String: Int], after old: [String: Mark]) -> [String: Mark] {
    Dictionary(repos.map { ($0.id, Mark($0, downloads: downloads[$0.id], old: old[$0.id])) }) { $1 }
}

/// Starts a mark for what has none yet, without hiding any change you have not seen.
public func filling(_ old: [String: Mark], from repos: [Repo], downloads: [String: Int]) -> [String: Mark] {
    var result = old
    for (id, new) in marks(of: repos, downloads: downloads, after: old) {
        let kept = old[id]
        result[id] = Mark(failing: kept?.failing ?? new.failing, alerts: kept?.alerts ?? new.alerts,
                          release: kept?.release ?? new.release, downloads: kept?.downloads ?? new.downloads)
    }
    return result
}

/// Download counts by release tag, as they were from `date` on.
public struct DownloadSample: Codable, Equatable, Sendable {
    public var date: Date
    public var counts: [String: Int]

    public init(date: Date, counts: [String: Int]) {
        self.date = date
        self.counts = counts
    }

    public var total: Int { counts.values.reduce(0, +) }
}

extension [DownloadSample] {
    /// Adds the counts if they changed or a day has passed (no new downloads is worth showing too),
    /// and forgets what is too old to compare a week with.
    public func recording(_ counts: [String: Int], now: Date = Date()) -> [DownloadSample] {
        if let last, last.counts == counts, now.timeIntervalSince(last.date) < 86400 { return self }
        let all = self + [DownloadSample(date: now, counts: counts)]
        // The newest one older than the window is what was true when the window began.
        let start = all.lastIndex { $0.date <= now.addingTimeInterval(-8 * 86400) } ?? 0
        return Array(all[start...])
    }

    /// New downloads by tag in the last `days`. `since` is later than that when we have not watched so long.
    /// nil until there is something to compare.
    public func gained(days: Double, now: Date = Date()) -> (byTag: [String: Int], total: Int, since: Date)? {
        let start = now.addingTimeInterval(-days * 86400)
        guard count > 1, let latest = last, let base = last(where: { $0.date <= start }) ?? first else { return nil }
        let byTag = Dictionary(uniqueKeysWithValues: latest.counts.map { ($0.key, Swift.max(0, $0.value - (base.counts[$0.key] ?? 0))) })
        return (byTag, byTag.values.reduce(0, +), Swift.max(base.date, start))
    }
}

extension [DownloadSample] {
    /// Compare one day with the preceding six. Avoid mistaking a gap or a release
    /// entering/leaving the tracked window for a change in download rate.
    public func downloadAnomaly(now: Date = Date()) -> String? {
        let day = 86400.0
        guard let latest = last, now.timeIntervalSince(latest.date) < day,
              let yesterday = last(where: { latest.date.timeIntervalSince($0.date) >= day }),
              let baseline = last(where: { latest.date.timeIntervalSince($0.date) >= 7 * day }),
              latest.date.timeIntervalSince(yesterday.date) < 1.25 * day,
              latest.date.timeIntervalSince(baseline.date) < 7.25 * day,
              baseline.counts.keys == yesterday.counts.keys, yesterday.counts.keys == latest.counts.keys,
              latest.counts.keys.allSatisfy({ key in
                  baseline.counts[key]! <= yesterday.counts[key]! && yesterday.counts[key]! <= latest.counts[key]!
              }) else { return nil }
        let recent = latest.total - yesterday.total
        let average = Double(yesterday.total - baseline.total) * day / yesterday.date.timeIntervalSince(baseline.date)
        if recent >= 10 && Double(recent) >= 3 * average { return "Download spike" }
        if average >= 10 && Double(recent) <= average / 3 { return "Download drop" }
        return nil
    }
}
