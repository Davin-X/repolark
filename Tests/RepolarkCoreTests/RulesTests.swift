import XCTest
@testable import RepolarkCore

private let url = URL(string: "https://example.com/me/a")!

private func repo(_ checks: CheckState = .passing, alerts: Alerts = .zero, prs: [PullRequest] = []) -> Repo {
    Repo(id: "me/a", url: url, checks: checks, alerts: alerts, pullRequests: prs)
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

    func testUnavailableAlertsAreNeverHealthy() {
        XCTAssertEqual(repo(alerts: .unavailable).state, .alertsUnknown)
        XCTAssertEqual(Menu(Snapshot(account: "me", repos: [repo(alerts: .unavailable)], inbox: Inbox())).unknownAlerts, 1)
        XCTAssertFalse(Menu(Snapshot(account: "me", repos: [repo(alerts: .unavailable)], inbox: Inbox())).isAllClear)
    }

    func testMenuAndBadge() {
        let inbox = Inbox(reviewRequests: [pr()], reviewRequestCount: 31)
        let repos = [repo(alerts: .open(count: 1, worst: .low)), repo(.failing), repo(.running),
                     repo(prs: [pr(update: true), pr(mine: true, conflicts: true)])]
        let menu = Menu(Snapshot(account: "me", repos: repos, inbox: inbox))
        XCTAssertEqual(menu.broken.map(\.kind), [.broken, .warning])
        XCTAssertEqual(menu.running.count, 1)
        XCTAssertEqual(menu.waiting.map(\.note), ["review", "conflicts"])
        XCTAssertEqual(menu.dependencyUpdates, 1)
        XCTAssertEqual(menu.badge, 32)
        XCTAssertEqual(Menu(Snapshot(account: "me", repos: repos, inbox: nil)).badge, 1)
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

    func testDashboardList() {
        let url = URL(string: "https://github.com/me/a")!
        let snapshot = Snapshot(account: "me", repos: [
            Repo(id: "me/Zed", url: url, checks: .passing, alerts: .zero),
            Repo(id: "me/web", url: url, checks: .failing),
            Repo(id: "me/api", url: url, checks: .passing, alerts: .zero),
        ], inbox: nil)
        XCTAssertEqual(snapshot.repos(.all).map(\.name), ["web", "api", "Zed"])
        XCTAssertEqual(snapshot.repos(.needsAttention).map(\.name), ["web"])
        XCTAssertEqual(snapshot.repos(.healthy, matching: "ze").map(\.name), ["Zed"])
        XCTAssertEqual(snapshot.repos(.withPullRequests).count, 0)
    }

    func testSummaryLine() {
        let url = URL(string: "https://github.com/me/a")!
        let broken = Repo(id: "me/a", url: url, checks: .failing)
        XCTAssertEqual(RepolarkCore.Menu(Snapshot(account: "me", repos: [broken], inbox: nil)).summary, "1 broken · 1 repo")
        let inbox = Inbox(reviewRequestCount: 2)
        XCTAssertEqual(RepolarkCore.Menu(Snapshot(account: "me", repos: [], inbox: inbox)).summary, "2 to review · 0 repos")
    }
}
