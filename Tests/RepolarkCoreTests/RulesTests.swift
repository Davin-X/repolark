import XCTest
@testable import RepolarkCore

private let url = URL(string: "https://example.com/me/a")!

private func repo(_ checks: CheckState = .passing, alerts: Alerts = .zero, prs: [PullRequest] = []) -> Repo {
    var repo = Repo(id: "me/a", url: url, checks: checks, alerts: alerts, pullRequests: prs)
    // All read, as GitHub sends them.
    repo.advisories = Array(repeating: Advisory(package: "p", summary: ""), count: alerts.count)
    return repo
}

private func pr(mine: Bool = false, update: Bool = false, checks: CheckState = .passing, conflicts: Bool = false) -> PullRequest {
    PullRequest(repo: "me/a", number: 1, url: url, isMine: mine, isDependencyUpdate: update, checks: checks, hasConflicts: conflicts)
}

final class RulesTests: XCTestCase {
    func testState() {
        XCTAssertEqual(repo(.failing).state, .broken)
        XCTAssertEqual(repo(alerts: .open(count: 1, worst: .high)).state, .broken)
        XCTAssertEqual(repo(alerts: .open(count: 1, worst: .low)).state, .check)
        XCTAssertEqual(repo(prs: [pr(conflicts: true)]).state, .check)
        XCTAssertEqual(repo(prs: [pr(checks: .failing)]).state, .check)
        XCTAssertEqual(repo(prs: [pr()]).state, .pullRequestsOpen)
        XCTAssertEqual(repo(.running).state, .running)
        XCTAssertEqual(repo().state, .healthy)
        XCTAssertEqual(repo(.none).state, .noChecks)
    }

    func testPullRequestRepos() {
        func pr(_ repo: String, _ number: Int, at seconds: Double, update: Bool = false) -> PullRequest {
            PullRequest(repo: repo, number: number, url: url, isDependencyUpdate: update, title: "Change \(number)",
                        updated: Date(timeIntervalSince1970: seconds))
        }
        let snapshot = Snapshot(account: "me", repos: [
            Repo(id: "me/old", url: url, pullRequests: [pr("me/old", 1, at: 10, update: true)]),
            Repo(id: "me/busy", url: url, pullRequests: [pr("me/busy", 3, at: 30), pr("me/busy", 2, at: 5, update: true)],
                 unlistedPullRequests: 15),
            Repo(id: "me/none", url: url),
            Repo(id: "me/muted", url: url, pullRequests: [pr("me/muted", 4, at: 40)]),
        ], inbox: Inbox())
        let all = snapshot.pullRequestRepos(.withPullRequests, muted: ["me/muted"])
        XCTAssertEqual(all.map(\.name), ["busy", "old"])
        XCTAssertEqual(all.map(\.unlistedPullRequests), [15, 0])
        let updates = snapshot.pullRequestRepos(.dependencyUpdates, muted: ["me/muted"])
        XCTAssertEqual(updates.map { $0.pullRequests.map(\.number) }, [[1], [2]])
        XCTAssertEqual(updates.map(\.unlistedPullRequests), [0, 0])
        let found = snapshot.pullRequestRepos(.withPullRequests, matching: "change 3")
        XCTAssertEqual(found.map { $0.pullRequests.map(\.number) }, [[3]])
        XCTAssertEqual(found[0].unlistedPullRequests, 0)
        XCTAssertEqual(snapshot.pullRequestRepos(.withPullRequests, matching: "#3").map(\.name), ["busy"])
    }

    func testUnavailableAlertsAreNeverHealthy() {
        XCTAssertEqual(repo(alerts: .unavailable).state, .alertsUnknown)
        XCTAssertEqual(Menu(Snapshot(account: "me", repos: [repo(alerts: .unavailable)], inbox: Inbox())).unknownAlerts, 1)
        XCTAssertFalse(Menu(Snapshot(account: "me", repos: [repo(alerts: .unavailable)], inbox: Inbox())).isAllClear)
    }

    func testMenuAndBadge() {
        let asked = PullRequest(repo: "me/b", number: 2, url: URL(string: "https://example.com/me/b/2")!)
        let inbox = Inbox(reviewRequests: [asked], reviewRequestCount: 31)
        func other(_ number: Int, mine: Bool = false, update: Bool = false, conflicts: Bool = false) -> PullRequest {
            PullRequest(repo: "me/a", number: number, url: URL(string: "https://example.com/\(number)")!,
                        isMine: mine, isDependencyUpdate: update, checks: .passing, hasConflicts: conflicts, author: "sam")
        }
        let repos = [repo(alerts: .open(count: 1, worst: .low)), repo(.failing), repo(.running),
                     repo(prs: [other(3, update: true), other(4, update: true, conflicts: true),
                                other(5, mine: true, conflicts: true), other(6, mine: true), other(7)])]
        let menu = Menu(Snapshot(account: "me", repos: repos, inbox: inbox))
        XCTAssertEqual(menu.needsYou.map(\.kind), [.broken, .review, .warning, .pullRequest])
        XCTAssertEqual(menu.needsYou.last?.note, "from sam")
        XCTAssertEqual(menu.worthALook.map(\.note), ["1 security alert · highest: low"])
        XCTAssertEqual(menu.dependencyUpdates, 2)
        XCTAssertEqual(menu.updatesPassing, 1)
        XCTAssertEqual(menu.stuckUpdates.map(\.note), ["conflicts"])
        XCTAssertEqual(menu.running, ["a"])
        XCTAssertEqual(menu.badge, 34)
        XCTAssertEqual(Menu(Snapshot(account: "me", repos: repos, inbox: nil)).badge, 3)
    }

    func testABrokenRepoSaysWhyAndForHowLong() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let run = URL(string: "https://example.com/run/1")!
        var broken = repo(.failing)
        broken.checkRuns = [Check(name: "lint", url: run), Check(name: "e2e"), Check(name: "docs")]
        broken.failingSince = now.addingTimeInterval(-3 * 86400)
        let row = Menu(Snapshot(account: "me", repos: [broken], inbox: Inbox()), now: now).needsYou[0]
        XCTAssertEqual(row.note, "main failing 3 days · checks: lint, e2e +1")
        XCTAssertEqual(row.url, run)
    }

    func testASnoozedItemStaysAwayUntilItsTimeOrAChange() {
        let now = Date(timeIntervalSince1970: 0)
        var snapshot = Snapshot(account: "me", repos: [repo(.failing)], inbox: Inbox())
        let row = Menu(snapshot, now: now).inbox[0]
        snapshot.snoozed = [row.key: row.snoozed(until: now.addingTimeInterval(60))]
        XCTAssertEqual(Menu(snapshot, now: now).badge, 0)
        XCTAssertEqual(Menu(snapshot, now: now).snoozedCount, 1)
        XCTAssertEqual(Menu(snapshot, now: now.addingTimeInterval(61)).badge, 1)
        snapshot.repos[0].checks = .running
        XCTAssertEqual(Menu(snapshot, now: now).heldSnoozes, snapshot.snoozed)
        snapshot.repos[0].checks = .passing
        XCTAssertEqual(Menu(snapshot, now: now).heldSnoozes, [:])
        snapshot.repos[0].checks = .failing
        snapshot.repos[0].alerts = .open(count: 1, worst: .critical)
        XCTAssertEqual(Menu(snapshot, now: now).badge, 1)
        XCTAssertEqual(Menu(snapshot, now: now).heldSnoozes, [:])
    }

    func testASnoozedAlertComesBackWhenItGetsWorse() {
        let now = Date(timeIntervalSince1970: 0)
        var snapshot = Snapshot(account: "me", repos: [repo(alerts: .open(count: 1, worst: .moderate))], inbox: Inbox())
        let row = Menu(snapshot, now: now).inbox[0]
        snapshot.snoozed = [row.key: row.snoozed(until: now.addingTimeInterval(60))]
        XCTAssertEqual(Menu(snapshot, now: now).snoozedCount, 1)
        snapshot.repos[0].alerts = .open(count: 1, worst: .critical)
        XCTAssertEqual(Menu(snapshot, now: now).snoozedCount, 0)
        // Saved before severity was kept: still held, and given one.
        snapshot.repos[0].alerts = .open(count: 1, worst: .moderate)
        snapshot.snoozed[row.key]?.severity = nil
        XCTAssertEqual(Menu(snapshot, now: now).heldSnoozes[row.key]?.severity, .moderate)
    }

    func testOnlyPassingUpdatesCountAsPassing() {
        var draft = pr(update: true)
        draft.isDraft = true
        let prs = [draft, pr(update: true, checks: .none), pr(update: true)]
        let menu = Menu(Snapshot(account: "me", repos: [repo(prs: prs)], inbox: Inbox()))
        XCTAssertEqual(menu.dependencyUpdates, 3)
        XCTAssertEqual(menu.updatesPassing, 1)
    }

    func testFailingSinceSurvivesNewCommits() {
        let old = Date(timeIntervalSince1970: 0), new = Date(timeIntervalSince1970: 500)
        var broken = repo(.failing)
        broken.failingSince = new
        let snapshot = Snapshot(account: "me", repos: [broken], inbox: nil)
        XCTAssertEqual(snapshot.remembering([:]).since, ["me/a": new])
        XCTAssertEqual(snapshot.remembering(["me/a": old]).snapshot.repos[0].failingSince, old)
        XCTAssertEqual(Snapshot(account: "me", repos: [repo(.running)], inbox: nil).remembering(["me/a": old]).since, ["me/a": old])
        XCTAssertEqual(Snapshot(account: "me", repos: [repo()], inbox: nil).remembering(["me/a": old]).since, [:])
    }

    func testAnIncompleteRepoIsNeverHealthy() {
        var partly = repo()
        partly.isIncomplete = true
        XCTAssertEqual(partly.state, .incomplete)
        XCTAssertFalse(Menu(Snapshot(account: "me", repos: [partly], inbox: Inbox())).isAllClear)
    }

    func testNewReviewRequestsAreNews() {
        XCTAssertEqual(news(in: [], reviews: [pr()], since: []).new, [], "already open when first looked at")
        let first = news(in: [], reviews: [pr()], since: ["reviews"])
        XCTAssertEqual(first.new.map(\.message), ["#1 wants your review"])
        XCTAssertEqual(news(in: [], reviews: [pr()], since: first.remember).new, [])
        XCTAssertEqual(news(in: [], reviews: nil, since: first.remember).remember, first.remember)
    }

    func testAllClearNeedsTheWholeAnswer() {
        XCTAssertTrue(Menu(Snapshot(account: "me", repos: [repo()], inbox: Inbox())).isAllClear)
        XCTAssertFalse(Menu(Snapshot(account: "me", repos: [repo()], inbox: nil)).isAllClear)
        XCTAssertFalse(Menu(Snapshot(account: "me", repos: [repo(.failing)], inbox: Inbox())).isAllClear)
    }

    func testMutedReposAreNotShownOrCounted() {
        let snapshot = Snapshot(account: "me", repos: [repo(.failing)], inbox: Inbox(reviewRequests: [pr()], reviewRequestCount: 31))
        let quiet = snapshot.muting(["me/a"])
        XCTAssertTrue(quiet.repos.isEmpty)
        XCTAssertEqual(quiet.inbox?.reviewRequestCount, 30)
    }

    func testChangesSinceYouLastLooked() {
        let url = URL(string: "https://github.com/me/a")!
        func repo(_ checks: CheckState) -> Repo { Repo(id: "me/a", url: url, checks: checks, alerts: .zero) }
        // The first look only remembers.
        let first = filling([:], from: [repo(.passing)], downloads: [:])
        XCTAssertEqual(changes(in: [repo(.passing)], downloads: [:], since: [:]), [])
        XCTAssertEqual(changes(in: [repo(.failing)], downloads: [:], since: first).map(\.kind), [.broke])
        // A new refresh must not hide what you have not seen.
        XCTAssertEqual(filling(first, from: [repo(.failing)], downloads: [:])["me/a"]?.failing, false)
        // A rebuild of a broken branch is neither fixed nor newly broken.
        let broken = marks(of: [repo(.failing)], downloads: [:], after: first)
        XCTAssertEqual(changes(in: [repo(.running)], downloads: [:], since: broken), [])
        XCTAssertEqual(changes(in: [repo(.passing)], downloads: [:], since: broken).map(\.kind), [.fixed])
    }

    func testRefreshSlowsDownNearTheLimit() {
        let now = Date()
        let url = URL(string: "https://github.com/me/a")!
        func building(_ minutesAgo: Double) -> [Repo] {
            [Repo(id: "me/a", url: url, checks: .running, lastCommitDate: now.addingTimeInterval(-minutesAgo * 60))]
        }
        func left(_ n: Int) -> RateLimit { RateLimit(remaining: n, reset: now.addingTimeInterval(1800)) }
        XCTAssertEqual(refreshDelay(building(5), limit: left(4000), now: now), 60)
        XCTAssertEqual(refreshDelay(building(90), limit: left(4000), now: now), 300) // stuck
        XCTAssertEqual(refreshDelay(building(5), limit: left(900), now: now), 300)
        XCTAssertEqual(refreshDelay(building(5), limit: left(0), now: now), 1805)
        // An old answer about a limit that has since filled up does not count.
        XCTAssertEqual(refreshDelay(building(5), limit: left(0), now: now.addingTimeInterval(1801)), 60)
        // The chosen interval, never below five minutes while the allowance is low.
        XCTAssertEqual(refreshDelay(building(90), limit: left(4000), minutes: 1, now: now), 60)
        XCTAssertEqual(refreshDelay(building(90), limit: left(900), minutes: 1, now: now), 300)
        XCTAssertEqual(refreshDelay(building(90), limit: left(4000), minutes: 15, now: now), 900)
        XCTAssertEqual(refreshDelay(building(90), limit: left(4000), minutes: 0, now: now), 300)
    }

    func testDownloadGrowth() {
        let now = Date()
        func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
        let one = [DownloadSample]().recording(["v1": 5], now: ago(20))
        XCTAssertNil(one.gained(days: 7, now: now))
        XCTAssertEqual(one.recording(["v1": 5], now: ago(19.5)), one)
        XCTAssertEqual(one.recording(["v1": 5], now: ago(18)).gained(days: 1, now: ago(18))?.total, 0)
        let log = one.recording(["v1": 8], now: ago(10)).recording(["v1": 10], now: ago(3))
            .recording(["v1": 11, "v2": 4], now: now)
        XCTAssertEqual(log.count, 3) // the one from 20 days ago is gone
        XCTAssertEqual(log.gained(days: 7, now: now)?.byTag, ["v1": 3, "v2": 4])
        XCTAssertEqual(log.gained(days: 1, now: now)?.total, 5)
    }

    func testOnlyNewBreakageIsNews() {
        let broken = repo(.failing, alerts: .open(count: 1, worst: .high))
        let first = news(in: [broken], since: nil)
        XCTAssertEqual(first.new, [])
        XCTAssertEqual(first.remember, ["me/a failing", "me/a alerts"])
        XCTAssertEqual(news(in: [broken], since: []).new.count, 2)
        XCTAssertEqual(news(in: [broken], since: first.remember).new, [])
        // Rebuilding, with alerts unreadable: remember both, so neither is announced again.
        XCTAssertEqual(news(in: [repo(.running, alerts: .unavailable)], since: first.remember).remember, first.remember)
        XCTAssertEqual(news(in: [repo()], since: first.remember).remember, [])
    }

    func testEachNewSeriousAlertIsAnnouncedOnce() {
        func alerted(_ numbers: [Int], of count: Int? = nil) -> Repo {
            var result = repo(alerts: .open(count: count ?? numbers.count, worst: .high))
            result.advisories = numbers.map { Advisory(package: "p", summary: "", severity: .high, number: $0) }
            return result
        }
        let first = news(in: [alerted([1])], since: [])
        XCTAssertEqual(first.new.count, 1)
        XCTAssertEqual(news(in: [alerted([1])], since: first.remember).new, [])
        let second = news(in: [alerted([1, 2])], since: first.remember)
        XCTAssertEqual(second.new.map(\.message), ["has another serious security alert"])
        XCTAssertEqual(news(in: [alerted([1, 2])], since: second.remember).new, [])
        // Only part read: the rest is still known afterwards.
        let part = news(in: [alerted([1], of: 2)], since: second.remember)
        XCTAssertEqual(news(in: [alerted([1, 2])], since: part.remember).new, [])
        // Seen by a version without numbers: no burst after the update.
        XCTAssertEqual(news(in: [alerted([1, 2])], since: ["me/a alerts"]).new, [])
    }

    func testAlertsNotAllReadSaySo() {
        var part = repo(alerts: .open(count: 2, worst: .low))
        part.advisories.removeLast()
        XCTAssertEqual(part.alertSummary, "2 security alerts · highest: low (not all read)")
    }

    func testDashboardList() {
        let url = URL(string: "https://github.com/me/a")!
        let snapshot = Snapshot(account: "me", repos: [
            Repo(id: "me/Zed", url: url, checks: .passing, alerts: .zero),
            Repo(id: "me/web", url: url, checks: .failing),
            Repo(id: "me/api", url: url, checks: .passing, alerts: .zero),
        ], inbox: nil)
        XCTAssertEqual(snapshot.repos(.all).map(\.name), ["web", "api", "Zed"])
        XCTAssertEqual(snapshot.repos(.broken).map(\.name), ["web"])
        XCTAssertEqual(snapshot.repos(.broken, muted: ["me/web"]).count, 0)
        XCTAssertEqual(snapshot.repos(.muted, muted: ["me/web"]).map(\.name), ["web"])
        XCTAssertEqual(snapshot.repos(.all, muted: ["me/web"]).count, 3)
        XCTAssertEqual(snapshot.repos(.healthy, matching: "ze").map(\.name), ["Zed"])
        XCTAssertEqual(snapshot.repos(.withPullRequests).count, 0)
    }

    func testAnIgnoredCheckNoLongerTurnsARepoRed() {
        func checks(_ runs: [Check], complete: Bool = true) -> CheckState {
            var broken = repo(.failing)
            broken.checkRuns = runs
            broken.hasAllChecks = complete
            return Snapshot(account: "me", repos: [broken], inbox: nil).ignoring(["me/a": ["optional"]]).repos[0].checks
        }
        let optional = Check(name: "optional")
        XCTAssertEqual(checks([optional, Check(name: "build", state: .passing)]), .passing)
        XCTAssertEqual(checks([optional, Check(name: "build", state: .running)]), .running)
        XCTAssertEqual(checks([optional]), .none)
        XCTAssertEqual(checks([optional, Check(name: "build")]), .failing)
        XCTAssertEqual(checks([optional], complete: false), .failing)
        XCTAssertEqual(checks([]), .failing)
        var broken = repo(.failing)
        broken.checkRuns = [optional]
        let quiet = Snapshot(account: "me", repos: [broken], inbox: Inbox()).ignoring(["me/a": ["optional"]])
        XCTAssertEqual(Menu(quiet).badge, 0)
    }

    func testOrganizationReposDoNotAskForEveryPullRequest() {
        func pull(_ number: Int, mine: Bool) -> PullRequest {
            PullRequest(repo: "org/a", number: number, url: URL(string: "https://example.com/org/\(number)")!,
                        isMine: mine, hasConflicts: true)
        }
        let shared = Repo(id: "org/a", url: url, pullRequests: [pull(1, mine: false), pull(2, mine: true)])
        let snapshot = Snapshot(account: "me", repos: [shared], inbox: Inbox(mineElsewhere: [pull(2, mine: true)]))
        XCTAssertEqual(Menu(snapshot).needsYou.map(\.title), ["a #2"], "only mine, and only once")
        XCTAssertEqual(snapshot.pullRequest(at: pull(1, mine: false).url)?.number, 1)
    }

    func testSummaryLine() {
        let url = URL(string: "https://github.com/me/a")!
        let broken = Repo(id: "me/a", url: url, checks: .failing)
        XCTAssertEqual(RepolarkCore.Menu(Snapshot(account: "me", repos: [broken], inbox: nil)).summary, "1 needs you · 1 repo")
        let inbox = Inbox(reviewRequestCount: 2)
        XCTAssertEqual(RepolarkCore.Menu(Snapshot(account: "me", repos: [], inbox: inbox)).summary, "2 need you · 0 repos")
    }

    func testUnansweredIssues() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let first = Issue(repo: "me/a", number: 14, title: "Bug",
                          url: URL(string: "https://example.com/me/a/issues/14")!,
                          author: "hubot", created: now.addingTimeInterval(-2 * 3600))
        let second = Issue(repo: "me/b", number: 3, title: "Docs",
                           url: URL(string: "https://example.com/me/b/issues/3")!,
                           author: "sam", created: now.addingTimeInterval(-3 * 86400))

        // Present, including more on GitHub than fetched.
        let snapshot = Snapshot(account: "me", repos: [repo()], inbox: Inbox(unansweredIssues: [first], unansweredIssueCount: 15))
        let menu = Menu(snapshot, now: now)
        XCTAssertEqual(menu.needsYou.map(\.kind), [.issue])
        XCTAssertEqual(menu.needsYou[0].title, "Bug")
        XCTAssertEqual(menu.needsYou[0].note, "a #14 · by hubot · 2 hours ago")
        XCTAssertEqual(menu.unlistedIssues, 14)
        XCTAssertEqual(menu.badge, 15)
        XCTAssertFalse(menu.issuesUnavailable)
        XCTAssertFalse(menu.isAllClear)
        XCTAssertEqual(snapshot.issue(at: first.url), first)

        // None.
        let none = Menu(Snapshot(account: "me", repos: [repo()], inbox: Inbox(unansweredIssues: [])), now: now)
        XCTAssertFalse(none.issuesUnavailable)
        XCTAssertEqual(none.badge, 0)
        XCTAssertTrue(none.isAllClear)

        // Refused / unavailable: never zero or all clear.
        let refused = Menu(Snapshot(account: "me", repos: [repo()], inbox: Inbox(unansweredIssues: nil)), now: now)
        XCTAssertTrue(refused.issuesUnavailable)
        XCTAssertFalse(refused.isAllClear)

        // Snoozed: stays asleep even as the age ticks forward, until its time expires; same-title issues stay separate.
        let sameTitle = Issue(repo: "me/a", number: 15, title: "Bug",
                              url: URL(string: "https://example.com/me/a/issues/15")!,
                              author: "sam", created: now.addingTimeInterval(-3600))
        var snoozedSnapshot = Snapshot(account: "me", repos: [repo()], inbox: Inbox(unansweredIssues: [first, sameTitle]))
        let rows = Menu(snoozedSnapshot, now: now).inbox
        snoozedSnapshot.snoozed = [
            rows[0].key: rows[0].snoozed(until: now.addingTimeInterval(7200)),
            rows[1].key: rows[1].snoozed(until: now.addingTimeInterval(7200)),
        ]
        XCTAssertEqual(Menu(snoozedSnapshot, now: now.addingTimeInterval(3600)).badge, 0)
        XCTAssertEqual(Menu(snoozedSnapshot, now: now.addingTimeInterval(3600)).snoozedCount, 2)
        XCTAssertEqual(Menu(snoozedSnapshot, now: now.addingTimeInterval(7201)).badge, 2)

        // Muted: drops matching repository's issues and lowers the total.
        let withMuted = Snapshot(account: "me", repos: [repo()],
                                 inbox: Inbox(unansweredIssues: [first, second], unansweredIssueCount: 10)).muting(["me/a"])
        XCTAssertEqual(withMuted.inbox?.unansweredIssues, [second])
        XCTAssertEqual(withMuted.inbox?.unansweredIssueCount, 9)

        // Notifications: already-open issues on first load are remembered, only new ones notify once; refused keeps seen.
        let initial = news(in: [], issues: [first], since: [])
        XCTAssertEqual(initial.new, [])
        let next = news(in: [], issues: [first, second], since: initial.remember)
        XCTAssertEqual(next.new.map(\.url), [second.url])
        XCTAssertEqual(news(in: [], issues: [first, second], since: next.remember).new, [])
        XCTAssertEqual(news(in: [], issues: nil, since: next.remember).remember, next.remember)
    }
}

final class HealthTests: XCTestCase {
    func testOnlyKnownHealthyReposCountAsHealthy() {
        let url = URL(string: "https://example.com")!
        let snapshot = Snapshot(account: "a", repos: [
            Repo(id: "a/ok", url: url, checks: .passing, alerts: .zero),
            Repo(id: "a/unknown-alerts", url: url, checks: .passing),
            Repo(id: "a/no-checks", url: url),
            Repo(id: "a/red", url: url, checks: .failing),
            Repo(id: "a/busy", url: url, checks: .running),
        ], inbox: nil)
        XCTAssertEqual(snapshot.health.map(\.health), [.broken, .running, .healthy, .noChecks, .unknown])
        XCTAssertEqual(snapshot.health.map(\.count), [1, 1, 1, 1, 1])
    }

    func testChecksumFilesAreNotDownloads() {
        let files = ["App.dmg", "SHA256SUMS.txt", "App.dmg.sha256", "App.dmg.asc", "checksums.txt"]
            .map { Release.File(name: $0, downloads: 3) }
        XCTAssertEqual(Release(tag: "v1", url: URL(string: "https://github.com")!, files: files).downloads, 3)
        XCTAssertEqual(Release(tag: "v1", url: URL(string: "https://github.com")!, files: files).downloadFiles.count, 1)
    }

    func testAPackageInSeveralRepositoriesIsListedOnce() {
        func repo(_ name: String, _ advisories: [Advisory]) -> Repo {
            Repo(id: "me/\(name)", url: URL(string: "https://example.com")!, advisories: advisories)
        }
        let found = Snapshot(account: "me", repos: [
            repo("a", [Advisory(package: "x", summary: "", severity: .low, fixedIn: "9.0", ecosystem: "NPM"),
                       Advisory(package: "y", summary: "", ecosystem: "NPM")]),
            repo("b", [Advisory(package: "x", summary: "", severity: .high, fixedIn: "10.0", ecosystem: "NPM")]),
            repo("c", [Advisory(package: "y", summary: "", ecosystem: "PIP")]),
        ], inbox: nil).sharedPackages
        XCTAssertEqual(found.map(\.package.name), ["x"])
        XCTAssertEqual(found.first?.repos, ["me/a", "me/b"])
        XCTAssertEqual(found.first?.package.fixedIn, "10.0")
        XCTAssertEqual(found.first?.package.worst, .high)
    }

    func testBillingBlockIsOneRowAndNotBrokenCode() {
        let billing = FailureReason(messages: ["The job was not started because recent account payments have failed or your spending limit needs to be increased."])
        func repo(_ name: String, checks: [String]) -> Repo {
            Repo(id: "me/\(name)", url: URL(string: "https://github.com/me/\(name)")!, checks: .failing, alerts: .zero,
                 checkRuns: checks.map { Check(name: $0, id: $0) })
        }
        let repos = [repo("a", checks: ["x"]), repo("b", checks: ["y"]), repo("c", checks: ["z", "code"])]
        let reasons = ["x": billing, "y": billing, "z": billing, "code": FailureReason(step: "Test", messages: ["boom"])]
        let snapshot = Snapshot(account: "me", repos: repos, inbox: Inbox()).explained(by: reasons)

        let menu = Menu(snapshot)
        XCTAssertEqual(menu.needsYou.map(\.title), ["Billing is blocking 2 repos", "c"], "one real failure keeps a repo of its own")
        XCTAssertEqual(menu.needsYou[0].url.absoluteString, "https://github.com/settings/billing")
        XCTAssertEqual(menu.badge, 2)
        XCTAssertFalse(menu.isAllClear)

        let blocked = news(in: snapshot.repos, since: [])
        XCTAssertEqual(blocked.new.map(\.repo), ["me/a", "me/c"], "said once for both")
        XCTAssertEqual(news(in: snapshot.repos, since: blocked.remember).new, [])
        XCTAssertEqual(news(in: snapshot.repos, since: [], account: "me").new[0].url.absoluteString, "https://github.com/settings/billing")
        XCTAssertEqual(news(in: snapshot.repos, since: [], muted: ["me/a"]).new.map(\.repo), ["me/b", "me/c"])
        // Once billing is fixed, a failure in the code is news.
        let real = Snapshot(account: "me", repos: [repo("a", checks: ["code"])], inbox: Inbox()).explained(by: reasons)
        XCTAssertEqual(news(in: real.repos, since: blocked.remember).new.map(\.message), ["main is failing"])
        // A reason we have not got is a failure, never a billing block.
        XCTAssertFalse(Snapshot(account: "me", repos: repos, inbox: Inbox()).explained(by: [:]).repos[0].isBillingBlocked)
    }
}

final class DownloadTrendTests: XCTestCase {
    func testOnlyComparableWindowsTriggerWarnings() {
        let now = Date()
        func sample(_ days: Int, _ count: Int, tag: String = "v1") -> DownloadSample {
            DownloadSample(date: now.addingTimeInterval(-86400 * Double(days)), counts: [tag: count])
        }
        let history = [sample(7, 100), sample(1, 160)]
        XCTAssertEqual((history + [sample(0, 190)]).downloadAnomaly(now: now), "Download spike")
        XCTAssertEqual((history + [sample(0, 163)]).downloadAnomaly(now: now), "Download drop")
        XCTAssertNil((history + [sample(0, 170)]).downloadAnomaly(now: now))
        XCTAssertNil((history + [sample(0, 200, tag: "v2")]).downloadAnomaly(now: now))
        XCTAssertNil(history.downloadAnomaly(now: now))
    }
}

final class ItemDateTests: XCTestCase {
    func testDatesPreserveUnknownValuesAndRepositoryPrecedence() {
        let link = URL(string: "https://github.com/me/a/pull/1")!
        let issueLink = URL(string: "https://github.com/me/a/issues/2")!
        let pull = PullRequest(repo: "me/a", number: 1, url: link)
        var review = pull
        review.updated = .distantPast
        let issue = Issue(repo: "me/a", number: 2, title: "Bug", url: issueLink, created: .distantPast)
        let inbox = Inbox(reviewRequests: [review], unansweredIssues: [issue])
        let snapshot = Snapshot(account: "me", repos: [Repo(id: "me/a", url: link, checks: .passing,
                                                           alerts: .zero, pullRequests: [pull])], inbox: inbox)
        let dates = snapshot.itemDates
        XCTAssertTrue(dates.keys.contains(link))
        XCTAssertNil(dates[link] ?? nil)
        XCTAssertEqual(dates[issueLink] ?? nil, issue.created)
    }
}
