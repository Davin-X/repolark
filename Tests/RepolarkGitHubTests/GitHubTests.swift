import RepolarkCore
import XCTest

@testable import RepolarkGitHub

final class GitHubTests: XCTestCase {
    private func repo(alertsOn: Bool = true, alerts: String = #"{"totalCount":0,"nodes":[]}"#,
                      state: String = "SUCCESS", pullRequests: String = "",
                      stars: Int? = nil, forks: Int? = nil) -> String {
        let starField = stars.map { #""stargazerCount":\#($0),"# } ?? ""
        let forkField = forks.map { #""forkCount":\#($0),"# } ?? ""
        return #"{"nameWithOwner":"me/a","url":"https://github.com/me/a","hasVulnerabilityAlertsEnabled":\#(alertsOn),"#
            + starField + forkField
            + #""vulnerabilityAlerts":\#(alerts),"defaultBranchRef":{"name":"main","target":{"statusCheckRollup":{"state":"\#(state)"}}},"#
            + #""pullRequests":{"nodes":[\#(pullRequests)]}}"#
    }

    private func page(_ repo: String, errors: String = "[]", next: Bool = false) -> Data {
        Data((#"{"data":{"viewer":{"login":"me","repositories":{"pageInfo":{"hasNextPage":\#(next),"endCursor":"c"},"#
            + #""nodes":[\#(repo)]}}},"errors":\#(errors)}"#).utf8)
    }

    private func alerts(_ data: Data) throws -> Alerts { try GitHub.parseRepos(data).repos[0].alerts }

    func testAvatarIsOptional() throws {
        XCTAssertNil(try GitHub.parseRepos(page(repo())).avatar)
        let data = String(decoding: page(repo()), as: UTF8.self)
            .replacingOccurrences(of: #""login":"me","#, with: #""login":"me","avatarUrl":"https://example.com/me.png","#)
        XCTAssertEqual(try GitHub.parseRepos(Data(data.utf8)).avatar?.absoluteString, "https://example.com/me.png")
    }

    func testAlerts() throws {
        XCTAssertEqual(try alerts(page(repo())), .zero)
        let two = #"{"totalCount":2,"nodes":[{"securityVulnerability":{"severity":"LOW"}},{"securityVulnerability":{"severity":"CRITICAL"}}]}"#
        XCTAssertEqual(try alerts(page(repo(alerts: two))), .open(count: 2, worst: .critical))
    }

    func testAlertsThatCannotBeReadAreNeverZero() throws {
        XCTAssertEqual(try alerts(page(repo(alertsOn: false))), .unavailable)
        XCTAssertTrue(try GitHub.parseRepos(page(repo(alertsOn: false))).repos[0].alertsDisabled)
        XCTAssertFalse(try GitHub.parseRepos(page(repo(alerts: "null"))).repos[0].alertsDisabled)
        XCTAssertEqual(try alerts(page(repo(alerts: "null"))), .unavailable)
        let refused = #"[{"message":"no","path":["viewer","repositories","nodes",0,"vulnerabilityAlerts"]}]"#
        XCTAssertEqual(try alerts(page(repo(), errors: refused)), .unavailable)
    }

    func testNotAllowedToAskWhetherAlertsAreOn() throws {
        let refused = #"[{"message":"no","path":["viewer","repositories","nodes",0,"hasVulnerabilityAlertsEnabled"]}]"#
        let data = String(decoding: page(repo(), errors: refused), as: UTF8.self)
            .replacingOccurrences(of: #""hasVulnerabilityAlertsEnabled":true"#, with: #""hasVulnerabilityAlertsEnabled":null"#)
        XCTAssertEqual(try alerts(Data(data.utf8)), .unavailable)
    }

    func testAnAnswerWithHolesFails() {
        XCTAssertThrowsError(try GitHub.parseRepos(page(repo(), errors: #"[{"message":"timeout"}]"#)))
        XCTAssertThrowsError(try GitHub.parseRepos(page("null")))
        XCTAssertThrowsError(try GitHub.parseRepos(Data(#"{"errors":[{"message":"rate limit"}]}"#.utf8)))
    }

    func testARefusedFieldOnlyMarksItsRepository() throws {
        func incomplete(_ path: String) throws -> Bool {
            let errors = #"[{"message":"no","path":["viewer","repositories","nodes",0,\#(path)]}]"#
            return try GitHub.parseRepos(page(repo(), errors: errors)).repos[0].isIncomplete
        }
        XCTAssertTrue(try incomplete(#""defaultBranchRef""#))
        XCTAssertTrue(try incomplete(#""defaultBranchRef","target","statusCheckRollup","contexts""#))
        XCTAssertFalse(try incomplete(#""defaultBranchRef","target","statusCheckRollup","contexts","nodes",0,"name""#))
    }

    func testStarsAndForks() throws {
        let present = try GitHub.parseRepos(page(repo(stars: 42, forks: 7))).repos[0]
        XCTAssertEqual(present.stars, 42)
        XCTAssertEqual(present.forks, 7)
        XCTAssertFalse(present.isIncomplete)

        let zero = try GitHub.parseRepos(page(repo(stars: 0, forks: 0))).repos[0]
        XCTAssertEqual(zero.stars, 0)
        XCTAssertEqual(zero.forks, 0)

        let missing = try GitHub.parseRepos(page(repo())).repos[0]
        XCTAssertNil(missing.stars)
        XCTAssertNil(missing.forks)
        XCTAssertFalse(missing.isIncomplete)

        let refusedErrors = #"[{"message":"no","path":["viewer","repositories","nodes",0,"stargazerCount"]},{"message":"no","path":["viewer","repositories","nodes",0,"forkCount"]}]"#
        let refused = try GitHub.parseRepos(page(repo(stars: 0, forks: 0), errors: refusedErrors)).repos[0]
        XCTAssertNil(refused.stars)
        XCTAssertNil(refused.forks)
        XCTAssertFalse(refused.isIncomplete)
    }

    func testFailedChecks() throws {
        let contexts = #""state":"FAILURE","contexts":{"nodes":[{"name":"lint","conclusion":"FAILURE","detailsUrl":"https://example.com/1"},"#
            + #"{"name":"build","conclusion":"SUCCESS"},{"context":"ci/e2e","state":"ERROR","targetUrl":"file:///etc/hosts"}]}"#
        let data = String(decoding: page(repo()), as: UTF8.self)
            .replacingOccurrences(of: #""state":"SUCCESS""#, with: contexts)
        let parsed = try GitHub.parseRepos(Data(data.utf8)).repos[0]
        XCTAssertEqual(parsed.checkRuns.map(\.state), [.failing, .passing, .failing])
        XCTAssertTrue(parsed.hasAllChecks)
        let more = data.replacingOccurrences(of: #""contexts":{"#, with: #""contexts":{"pageInfo":{"hasNextPage":true},"#)
        XCTAssertFalse(try GitHub.parseRepos(Data(more.utf8)).repos[0].hasAllChecks)
        let found = parsed.failedChecks
        XCTAssertEqual(found.map(\.name), ["lint", "ci/e2e"])
        XCTAssertEqual(found.map { $0.url?.absoluteString }, ["https://example.com/1", nil])
    }

    func testRepoAndPullRequest() throws {
        let pr = #"{"number":7,"url":"https://github.com/me/a/pull/7","mergeable":"UNKNOWN","reviewDecision":null,"#
            + #""author":{"login":"dependabot"},"repository":{"nameWithOwner":"me/a"},"#
            + #""commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"ERROR"}}}]}}"#
        let result = try GitHub.parseRepos(page(repo(state: "PENDING", pullRequests: pr), next: true))
        XCTAssertEqual(result.account, "me")
        XCTAssertEqual(result.next, "c")
        XCTAssertEqual(result.repos[0].checks, .running)
        let found = result.repos[0].pullRequests[0]
        XCTAssertTrue(found.isDependencyUpdate)
        XCTAssertFalse(found.isMine)
        XCTAssertFalse(found.hasConflicts)
        XCTAssertEqual(found.checks, .failing)
    }

    func testPullRequestDetails() throws {
        let pr = #"{"number":8,"url":"https://github.com/me/a/pull/8","mergeable":"MERGEABLE","reviewDecision":"APPROVED","#
            + #""isDraft":true,"updatedAt":"2026-12-11T10:00:00Z","headRefName":"feat","baseRefName":"main","#
            + #""author":{"login":"me"},"repository":{"nameWithOwner":"me/a"},"#
            + #""commits":{"nodes":[]}}"#
        let found = try GitHub.parseRepos(page(repo(state: "SUCCESS", pullRequests: pr), next: false)).repos[0].pullRequests[0]
        XCTAssertTrue(found.isDraft)
        XCTAssertTrue(found.isApproved)
        XCTAssertEqual(found.updated, Date(timeIntervalSince1970: 1_796_983_200))
        XCTAssertEqual([found.branch, found.base], ["feat", "main"])
    }

    func testRepositoryField() throws {
        XCTAssertEqual(try GitHub.repositoryField("me/a"), #"repository(owner: "me", name: "a")"#)
        XCTAssertEqual(try GitHub.repositoryField(#"me/a"b"#), #"repository(owner: "me", name: "a\"b")"#)
        XCTAssertThrowsError(try GitHub.repositoryField("me"))
    }

    func testChangeSize() throws {
        let data = #"{"data":{"repository":{"pullRequest":{"additions":12,"deletions":3,"changedFiles":2}}}}"#
        XCTAssertEqual(try GitHub.parseChangeSize(Data(data.utf8)), ChangeSize(additions: 12, deletions: 3, files: 2))
        XCTAssertThrowsError(try GitHub.parseChangeSize(Data(#"{"data":{"repository":null},"errors":[{"message":"no"}]}"#.utf8)))
    }

    func testInbox() {
        let search = #"{"issueCount":31,"nodes":[]}"#
        let data = #"{"reviews":\#(search),"elsewhere":\#(search)}"#
        XCTAssertEqual(GitHub.parseInbox(Data(#"{"data":\#(data)}"#.utf8), account: "me")?.reviewRequestCount, 31)
        XCTAssertNil(GitHub.parseInbox(Data(#"{"data":\#(data),"errors":[{"message":"no"}]}"#.utf8), account: "me"))
        XCTAssertNil(GitHub.parseInbox(Data("{}".utf8), account: "me"))
    }

    func testUnansweredIssues() {
        let node = #"{"number":14,"title":"Bug","url":"https://github.com/me/a/issues/14","createdAt":"2026-12-11T10:00:00Z","author":{"login":"hubot"},"repository":{"nameWithOwner":"me/a"}}"#
        let ghost = #"{"number":15,"title":"Ghost","url":"https://github.com/me/a/issues/15","createdAt":"2026-12-11T10:00:00Z","author":null,"repository":{"nameWithOwner":"me/a"}}"#
        let present = #"{"data":{"unanswered":{"issueCount":120,"nodes":[\#(node),\#(ghost)]}}}"#
        let parsed = GitHub.parseIssues(Data(present.utf8))
        XCTAssertEqual(parsed?.count, 120)
        XCTAssertEqual(parsed?.issues.count, 2)
        XCTAssertEqual(parsed?.issues.first, Issue(repo: "me/a", number: 14, title: "Bug",
                                                  url: URL(string: "https://github.com/me/a/issues/14")!,
                                                  author: "hubot", created: Date(timeIntervalSince1970: 1_796_983_200)))
        XCTAssertEqual(parsed?.issues.last?.author, "")

        let none = #"{"data":{"unanswered":{"issueCount":0,"nodes":[]}}}"#
        let empty = GitHub.parseIssues(Data(none.utf8))
        XCTAssertEqual(empty?.count, 0)
        XCTAssertEqual(empty?.issues, [])

        let refused = #"{"data":{"unanswered":null},"errors":[{"message":"Resource not accessible by integration"}]}"#
        XCTAssertNil(GitHub.parseIssues(Data(refused.utf8)))
        XCTAssertNil(GitHub.parseIssues(Data("{}".utf8)))
    }

    func testIssuesPermissionFromInstallations() throws {
        let ownRepo = [Repo(id: "me/a", url: URL(string: "https://github.com/me/a")!)]
        func page(_ installations: String, total: Int? = nil) throws -> GitHub.InstallationsPage {
            let count = total ?? installations.components(separatedBy: #""account""#).count - 1
            return try GitHub.parseInstallations(Data(#"{"total_count":\#(count),"installations":[\#(installations)]}"#.utf8))
        }
        let granted = #"{"account":{"login":"me"},"permissions":{"contents":"read","issues":"read"}}"#
        let write = #"{"account":{"login":"me"},"permissions":{"issues":"write"}}"#
        let missing = #"{"account":{"login":"me"},"permissions":{"contents":"read"}}"#
        let orgMissing = #"{"account":{"login":"other-org"},"permissions":{"contents":"read"}}"#

        // Granted (read or write), even across pages or when an unrelated org installation lacks issues.
        XCTAssertTrue(try GitHub.canReadIssues(in: [page("\(granted),\(orgMissing)")], account: "me", repos: ownRepo))
        XCTAssertTrue(try GitHub.canReadIssues(in: [page(orgMissing, total: 2), page(granted, total: 2)], account: "me", repos: ownRepo))
        XCTAssertTrue(try GitHub.canReadIssues(in: [page(write)], account: "me", repos: ownRepo))

        // Missing: user's installation lacks "issues", or user's repo has no matching installation.
        XCTAssertFalse(try GitHub.canReadIssues(in: [page(missing)], account: "me", repos: ownRepo))
        XCTAssertFalse(try GitHub.canReadIssues(in: [page(orgMissing)], account: "me", repos: ownRepo))

        // Failed lookup: empty response list, malformed JSON, or truncated page.
        XCTAssertFalse(GitHub.canReadIssues(in: [], account: "me", repos: ownRepo))
        XCTAssertThrowsError(try GitHub.parseInstallations(Data("not-json".utf8)))
        XCTAssertFalse(try GitHub.canReadIssues(in: [page(granted, total: 2)], account: "me", repos: ownRepo))
    }

    func testToken() throws {
        let now = Date(timeIntervalSince1970: 0)
        func parse(_ json: String) throws -> GitHub.Poll { try GitHub.parseToken(Data(json.utf8), now: now) }
        XCTAssertEqual(try parse(#"{"access_token":"a","refresh_token":"r","expires_in":60}"#),
                       .signedIn(GitHub.Token(access: "a", refresh: "r", expires: now.addingTimeInterval(60))))
        XCTAssertEqual(try parse(#"{"error":"authorization_pending"}"#), .wait)
        XCTAssertEqual(try parse(#"{"error":"slow_down"}"#), .slowDown)
        XCTAssertEqual(try parse(#"{"error":"access_denied"}"#), .failed("Sign-in was cancelled on GitHub."))
        XCTAssertTrue(GitHub.Token(access: "a", expires: now).needsRefresh)
        XCTAssertFalse(GitHub.Token(access: "a").needsRefresh)
    }

    func testReasons() throws {
        let steps = #""steps":{"nodes":[{"name":"Set up","conclusion":"SUCCESS"},{"name":"Test","conclusion":"FAILURE"}]}"#
        let notes = #""annotations":{"nodes":[{"message":"old node","annotationLevel":"WARNING"},{"message":"Process completed with exit code 1.","annotationLevel":"FAILURE"},{"message":"boom","annotationLevel":"FAILURE"}]}"#
        let data = #"{"data":{"nodes":[{"id":"a",\#(steps),\#(notes)},null,{}]}}"#
        XCTAssertEqual(try GitHub.parseReasons(Data(data.utf8)), ["a": FailureReason(step: "Test", messages: ["boom"])])
        XCTAssertThrowsError(try GitHub.parseReasons(Data(#"{"errors":[{"message":"no"}]}"#.utf8)))
    }

    /// GitHub's own answer for a job it never started, so the wording we match is the one it sends.
    func testABillingBlockIsRecognised() throws {
        let data = #"""
        {"data":{"nodes":[{"id":"a","steps":{"nodes":[]},"annotations":{"nodes":[
        {"message":"The job was not started because recent account payments have failed or your spending limit needs to be increased. Please check the 'Billing & plans' section in your settings","annotationLevel":"FAILURE"},
        {"message":"Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times.","annotationLevel":"NOTICE"}]}}]}}
        """#
        let repo = Repo(id: "me/a", url: URL(string: "https://github.com/me/a")!, checks: .failing, checkRuns: [Check(name: "test", id: "a")])
        let snapshot = Snapshot(account: "me", repos: [repo], inbox: nil).explained(by: try GitHub.parseReasons(Data(data.utf8)))
        XCTAssertTrue(snapshot.repos[0].isBillingBlocked)
    }

    /// Lines from a real failed job: the clean-up after the error must not push the failure out.
    func testALogIsCutAtItsErrorNotAtItsEnd() {
        let log = """
        2026-09-27T08:15:08.7276476Z ##[group]Run bash scripts/audit_repo.sh
        2026-09-27T08:15:08.7276829Z \u{1B}[36;1mbash scripts/audit_repo.sh\u{1B}[0m
        2026-09-27T08:15:08.7346497Z ##[endgroup]
        2026-09-27T08:15:08.7691561Z FAIL  default branch is 'main' (got 'HEAD')
        2026-09-27T08:15:08.7692065Z 8 passed, 1 failed
        2026-09-27T08:15:08.7706971Z ##[error]Process completed with exit code 1.
        2026-09-27T08:15:08.7868447Z Post job cleanup.
        2026-09-27T08:15:08.9931894Z Cleaning up orphan processes
        """
        XCTAssertEqual(GitHub.logTail(log.replacingOccurrences(of: "\n", with: "\r\n")), """
        FAIL  default branch is 'main' (got 'HEAD')
        8 passed, 1 failed
        Process completed with exit code 1.
        """)
        XCTAssertEqual(GitHub.logTail(""), "")
    }

    func testOnlyAnActionsJobOfThatRepositoryHasALog() {
        let job = URL(string: "https://github.com/me/a/actions/runs/1/job/2")
        XCTAssertEqual(GitHub.jobID(job, repo: "me/a"), 2)
        XCTAssertNil(GitHub.jobID(job, repo: "me/b"))
        XCTAssertNil(GitHub.jobID(URL(string: "https://ci.example.com/me/a/actions/runs/1/job/2"), repo: "me/a"))
    }

    func testTheTokenIsNotSentToTheLogsStorageHost() async {
        var redirect = URLRequest(url: URL(string: "https://storage.example.com/log")!)
        redirect.setValue("Bearer secret", forHTTPHeaderField: "Authorization")
        let task = URLSession.shared.dataTask(with: redirect)
        let sent = await GitHub.DropAuthorization().urlSession(.shared, task: task, willPerformHTTPRedirection: HTTPURLResponse(),
                                                              newRequest: redirect)
        XCTAssertNil(sent?.value(forHTTPHeaderField: "Authorization"))
    }

    func testAPreReleaseOnlyRepositoryStillHasARelease() throws {
        let beta = #""newest":{"nodes":[{"tagName":"v1-beta","url":"https://github.com/me/a","isPrerelease":true}]},"#
        let json = repo().replacingOccurrences(of: #""pullRequests":{"#, with: beta + #""pullRequests":{"totalCount":25,"#)
        let found = try GitHub.parseRepos(page(json)).repos[0]
        XCTAssertEqual(found.latestRelease?.tag, "v1-beta")
        XCTAssertEqual(found.unlistedPullRequests, 25)
    }

    func testReleases() throws {
        let asset = #"{"nodes":[{"name":"a.zip","downloadCount":3},{"name":"a.dmg","downloadCount":4}]}"#
        let nodes = #"[{"tagName":"v2","url":"https://github.com/me/a/releases/tag/v2","isDraft":true},{"tagName":"v1","url":"https://github.com/me/a/releases/tag/v1","releaseAssets":\#(asset)}]"#
        let history = try GitHub.parseReleases(Data(#"{"data":{"repository":{"releases":{"totalCount":2,"nodes":\#(nodes)}}}}"#.utf8))
        XCTAssertEqual(history.total, 1)
        XCTAssertEqual(history.recent.map(\.tag), ["v1"])
        XCTAssertEqual(history.downloads, 7)
        XCTAssertThrowsError(try GitHub.parseReleases(Data(#"{"errors":[{"message":"no"}]}"#.utf8)))
    }

    func testRiskyPackages() {
        let repo = Repo(id: "me/a", url: URL(string: "https://github.com/me/a")!, advisories: [
            Advisory(package: "b", summary: "mild", severity: .low, fixedIn: "2.0"),
            Advisory(package: "a", summary: "old", severity: .moderate, fixedIn: "9.0"),
            Advisory(package: "a", summary: "bad", severity: .critical, fixedIn: "10.0"),
            Advisory(package: "b", summary: "no fix", severity: .high),
        ])
        XCTAssertEqual(repo.riskyPackages.map(\.name), ["a", "b"])
        XCTAssertEqual(repo.riskyPackages[0].fixedIn, "10.0")
        XCTAssertEqual(repo.riskyPackages[0].summary, "bad")
        XCTAssertNil(repo.riskyPackages[1].fixedIn)
        XCTAssertEqual(repo.riskyPackages[0].fixNote, "Fix: update to 10.0")
        var partly = repo
        partly.advisories = [Advisory(package: "c", summary: "x", fixedIn: "1.0"), Advisory(package: "c", summary: "y")]
        XCTAssertEqual(partly.riskyPackages[0].fixNote, "Fix available for 1 of 2 alerts")
        partly.advisories.removeFirst()
        XCTAssertEqual(partly.riskyPackages[0].fixNote, "No fix available")
    }

    func testReadsAPageOfAlerts() throws {
        let data = Data("""
        {"data":{"repository":{"vulnerabilityAlerts":{"totalCount":101,"pageInfo":{"hasNextPage":true,"endCursor":"c"},
        "nodes":[{"number":7,"securityVulnerability":{"severity":"CRITICAL","package":{"name":"p","ecosystem":"NPM"}}}]}}}}
        """.utf8)
        let page = try GitHub.parseAlertPage(data)
        XCTAssertEqual(page.advisories.map(\.number), [7])
        XCTAssertEqual(page.advisories.map(\.severity), [.critical])
        XCTAssertEqual(page.next, "c")
        XCTAssertThrowsError(try GitHub.parseAlertPage(Data(#"{"errors":[{"message":"no"}]}"#.utf8)))
    }
}

extension GitHubTests {
    func testTracebackSurvivesCleanup() {
        let text = "Traceback (most recent call last):\n  File foo\nValueError: missing\n"
            + String(repeating: "cleanup\n", count: 40) + "##[error]exit 1"
        let excerpt = GitHub.logTail(text)
        XCTAssertTrue(excerpt.contains("ValueError: missing"))
        XCTAssertTrue(excerpt.hasSuffix("exit 1"))
    }
}

extension GitHubTests {
    func testSelectedPullRequestFailures() throws {
        let json = """
        {"data":{"repository":{"pullRequest":{"additions":4,"deletions":1,"changedFiles":2,
          "commits":{"nodes":[{"commit":{"statusCheckRollup":{"state":"FAILURE","contexts":{"nodes":[
            {"name":"lint","conclusion":"FAILURE","detailsUrl":"https://github.com/me/a/actions/runs/1/job/2"},
            {"context":"external","state":"ERROR","targetUrl":"file:///private"},
            {"name":"tests","conclusion":"SUCCESS"}
          ]}}}}]}}}}}
        """
        let result = try GitHub.parseChangeSize(Data(json.utf8))
        XCTAssertEqual(result.failedChecks?.map(\.name), ["lint", "external"])
        XCTAssertNil(result.failedChecks?.last?.url)
    }
}
