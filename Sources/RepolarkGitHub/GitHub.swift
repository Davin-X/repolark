import Foundation
import os
import RepolarkCore

/// Device flow sign-in and the one fetch that becomes a `Snapshot`. Read-only.
public enum GitHub {
    /// Public by design: the device flow has no client secret.
    static let clientID = "Iv23liY7HUddgqsYHh0J"

    // Ephemeral, so GitHub's answers are not cached on disk. (UserDefaults still keeps the names of seen breakage.)
    private static let session = URLSession(configuration: .ephemeral)

    /// From GitHub's latest answer, refusals included.
    public static let rateLimit = OSAllocatedUnfairLock<RateLimit?>(initialState: nil)

    public struct Failure: LocalizedError {
        public let errorDescription: String?
        var status: Int?
        init(_ message: String, status: Int? = nil) { (errorDescription, self.status) = (message, status) }
    }

    /// The token no longer works; only signing in again helps.
    public struct SignedOut: Error {}

    // MARK: Sign-in

    public struct DeviceCode: Decodable, Sendable {
        public let deviceCode: String
        public let userCode: String
        public let verificationUri: URL
        public let expiresIn: Int
        public let interval: Int
    }

    public struct Token: Codable, Sendable, Equatable {
        public var access: String
        public var refresh: String?
        public var expires: Date?

        public var needsRefresh: Bool { expires.map { $0.timeIntervalSinceNow < 300 } ?? false }
    }

    public enum Poll: Sendable, Equatable {
        case signedIn(Token)
        case wait, slowDown
        case failed(String)
    }

    public static func requestCode() async throws -> DeviceCode {
        let data = try await post("https://github.com/login/device/code", ["client_id": clientID])
        return try decoder.decode(DeviceCode.self, from: data)
    }

    public static func poll(_ code: DeviceCode) async throws -> Poll {
        try parseToken(await post("https://github.com/login/oauth/access_token", [
            "client_id": clientID,
            "device_code": code.deviceCode,
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
        ]))
    }

    /// The old token stops working, so save the new one at once.
    public static func refresh(_ token: Token) async throws -> Token {
        guard let refresh = token.refresh else { throw SignedOut() }
        let answer = try parseToken(await post("https://github.com/login/oauth/access_token", [
            "client_id": clientID, "grant_type": "refresh_token", "refresh_token": refresh,
        ]))
        guard case .signedIn(let new) = answer else { throw SignedOut() }
        return new
    }

    static func parseToken(_ data: Data, now: Date = Date()) throws -> Poll {
        struct Answer: Decodable {
            var accessToken: String?
            var refreshToken: String?
            var expiresIn: Int?
            var error: String?
        }
        let answer = try decoder.decode(Answer.self, from: data)
        if let access = answer.accessToken {
            return .signedIn(Token(access: access, refresh: answer.refreshToken,
                                   expires: answer.expiresIn.map { now.addingTimeInterval(Double($0)) }))
        }
        switch answer.error {
        case "authorization_pending": return .wait
        case "slow_down": return .slowDown
        case "expired_token": return .failed("The code expired. Try again.")
        case "access_denied": return .failed("Sign-in was cancelled on GitHub.")
        default: return .failed("GitHub refused to sign in (\(answer.error ?? "no reason given")).")
        }
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private static func post(_ url: String, _ form: [String: String]) async throws -> Data {
        var body = URLComponents()
        body.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data((body.percentEncodedQuery ?? "").utf8)
        return try await send(request)
    }

    private static func send(_ request: URLRequest, delegate: URLSessionTaskDelegate? = nil) async throws -> Data {
        let (data, response) = try await session.data(for: request, delegate: delegate)
        let http = response as? HTTPURLResponse
        if let remaining = http?.value(forHTTPHeaderField: "x-ratelimit-remaining").flatMap(Int.init),
           let reset = http?.value(forHTTPHeaderField: "x-ratelimit-reset").flatMap(Double.init) {
            rateLimit.withLock { $0 = RateLimit(remaining: remaining, reset: Date(timeIntervalSince1970: reset)) }
        }
        let status = http?.statusCode ?? 0
        if status == 401 { throw SignedOut() }
        guard status == 200 else { throw Failure("GitHub answered with error \(status).", status: status) }
        return data
    }

    // MARK: Fetch

    private static let reposQuery = """
    query($cursor: String) { viewer { login avatarUrl(size: 96)
      repositories(first: 50, after: $cursor, affiliations: [OWNER, ORGANIZATION_MEMBER], ownerAffiliations: [OWNER, ORGANIZATION_MEMBER], isArchived: false, orderBy: {field: PUSHED_AT, direction: DESC}) {
        pageInfo { hasNextPage endCursor }
        nodes { nameWithOwner url hasVulnerabilityAlertsEnabled stargazerCount forkCount
          latestRelease { tagName url publishedAt }
          newest: releases(first: 1, orderBy: {field: CREATED_AT, direction: DESC}) { nodes { tagName url publishedAt isDraft isPrerelease } }
          vulnerabilityAlerts(states: OPEN, first: 100) { \(alertFields) }
          defaultBranchRef { name target { ... on Commit { committedDate messageHeadline statusCheckRollup { state
            contexts(first: 50) { pageInfo { hasNextPage } nodes { ... on CheckRun { id name conclusion detailsUrl } ... on StatusContext { context state targetUrl } } }
          } } } }
          pullRequests(states: OPEN, first: 20, orderBy: {field: UPDATED_AT, direction: DESC}) { totalCount nodes { \(prFields) } }
        }
      }
    } }
    """

    private static let alertFields = "totalCount nodes { number createdAt securityVulnerability { severity package { name ecosystem } firstPatchedVersion { identifier } } securityAdvisory { summary } }"

    private static let inboxQuery = """
    query {
      reviews: search(type: ISSUE, first: 100, query: "is:open is:pr archived:false review-requested:@me") { issueCount nodes { ... on PullRequest { \(prFields) } } }
      elsewhere: search(type: ISSUE, first: 100, query: "is:open is:pr archived:false author:@me -user:@me") { issueCount nodes { ... on PullRequest { \(prFields) } } }
    }
    """

    private static let issuesQuery = """
    query {
      unanswered: search(type: ISSUE, first: 100, query: "is:issue is:open archived:false user:@me -author:@me comments:0 sort:created-desc") {
        issueCount
        nodes { ... on Issue { number title url createdAt author { login } repository { nameWithOwner } } }
      }
    }
    """

    private static let prFields = """
    number title url mergeable reviewDecision isDraft updatedAt headRefName baseRefName author { login } repository { nameWithOwner } \
    commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
    """

    public static func snapshot(_ token: Token) async throws -> Snapshot {
        var repos: [Repo] = []
        var account = ""
        var avatar: URL?
        var cursor: String?
        repeat {
            let page = try parseRepos(await graphQL(reposQuery, cursor: cursor, token: token))
            account = page.account
            avatar = page.avatar
            repos += page.repos
            cursor = page.next
        } while cursor != nil

        for index in repos.indices where repos[index].hasUnreadAlerts {
            repos[index] = try await readingAllAlerts(repos[index], token: token)
        }

        var errors = [String: String]()
        var inbox: Inbox?
        do {
            inbox = parseInbox(try await graphQL(inboxQuery, cursor: nil, token: token), account: account)
        } catch is SignedOut {
            throw SignedOut()
        } catch {
            errors["Reviews"] = error.localizedDescription
        }
        if var found = inbox {
            var issues: (issues: [Issue], count: Int)?
            do {
                if try await canReadIssues(account: account, repos: repos, token: token) {
                    issues = parseIssues(try await graphQL(issuesQuery, cursor: nil, token: token))
                } else {
                    errors["Issues"] = "Issues read access could not be verified for all owners."
                }
            } catch is SignedOut {
                throw SignedOut()
            } catch {
                errors["Issues"] = error.localizedDescription
            }
            found.unansweredIssues = issues?.issues
            found.unansweredIssueCount = issues?.count ?? 0
            inbox = found
        }
        var result = Snapshot(account: account, repos: repos, inbox: inbox, avatar: avatar)
        result.sourceErrors = errors
        return result
    }

    /// Asked only for the repository you are looking at: inside the main query it would cost far too much.
    public static func reasons(_ ids: [String], token: Token) async throws -> [String: FailureReason] {
        // A JSON array of strings is also a GraphQL list, safely quoted.
        let list = String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        let query = "query { nodes(ids: \(list)) { ... on CheckRun { id steps(first: 50) { nodes { name conclusion } } annotations(first: 20) { nodes { message annotationLevel } } } } }"
        return try parseReasons(await graphQL(query, cursor: nil, token: token))
    }

    static func parseReasons(_ data: Data) throws -> [String: FailureReason] {
        let reply = try JSONDecoder().decode(Reply<ReasonsData>.self, from: data)
        guard let found = reply.data else { throw Failure(reply.errors?.first?.message ?? "GitHub sent no data.") }
        return found.nodes.reduce(into: [:]) { reasons, node in
            guard let node, let id = node.id else { return }
            let step = node.steps?.nodes.compactMap { $0 }.first { $0.conclusion == "FAILURE" }?.name
            let errors = node.annotations?.nodes.compactMap { $0 }.filter { $0.annotationLevel == "FAILURE" }.map(\.message) ?? []
            // "exit code 1" says nothing when there is a real message.
            let useful = errors.filter { !$0.hasPrefix("Process completed with exit code") }
            reasons[id] = FailureReason(step: step, messages: Array((useful.isEmpty ? errors : useful).prefix(3)))
        }
    }

    // MARK: Logs

    private static func repositoryData(_ repo: String, path: String, token: Token,
                                       query: [URLQueryItem] = [], diff: Bool = false) async throws -> Data {
        let endpoint = URL(string: "https://api.github.com/repos")!.appending(path: repo).appending(path: path)
        var request = URLRequest(url: query.isEmpty ? endpoint : endpoint.appending(queryItems: query))
        request.setValue("Bearer \(token.access)", forHTTPHeaderField: "Authorization")
        if diff { request.setValue("application/vnd.github.diff", forHTTPHeaderField: "Accept") }
        return try await send(request, delegate: DropAuthorization())
    }

    public static func diff(_ pr: PullRequest, token: Token) async throws -> String {
        let data = try await repositoryData(pr.repo, path: "pulls/\(pr.number)", token: token, diff: true)
        return String(decoding: data.prefix(64000), as: UTF8.self) + (data.count > 64000 ? "\n… Preview truncated" : "")
    }

    public struct Run: Decodable, Sendable {
        public let html_url: URL
        public let created_at: Date
    }

    public static func previousSuccess(repo: String, run: Int, token: Token) async throws -> Run? {
        struct Workflow: Decodable {
            let workflow_id: Int
            let head_branch: String
            let created_at: String
        }
        struct Page: Decodable { let workflow_runs: [Run] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try await repositoryData(repo, path: "actions/runs/\(run)", token: token)
        let current = try decoder.decode(Workflow.self, from: data)
        let query = [URLQueryItem(name: "branch", value: current.head_branch),
                     URLQueryItem(name: "created", value: "<" + current.created_at),
                     URLQueryItem(name: "status", value: "success"), URLQueryItem(name: "per_page", value: "1")]
        let page = try await repositoryData(repo, path: "actions/workflows/\(current.workflow_id)/runs",
                                            token: token, query: query)
        return try decoder.decode(Page.self, from: page).workflow_runs.first
    }

    public enum JobLog: Sendable, Equatable {
        /// Asked, not answered yet: a long log takes seconds.
        case loading
        case text(String)
        /// The GitHub App may not read Actions yet.
        case needsPermission
        /// GitHub deletes old logs.
        case gone
        case failed
    }

    /// The log of an Actions job. nil when the check is not one, or you stopped looking.
    public static func log(_ check: Check, repo: String, token: Token) async -> JobLog? {
        guard let job = jobID(check.url, repo: repo) else { return nil }
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/actions/jobs/\(job)/logs")!)
        request.setValue("Bearer \(token.access)", forHTTPHeaderField: "Authorization")
        do {
            // shortcut: the whole log is downloaded to show its end; stream it if logs of many MB are slow.
            let tail = logTail(String(decoding: try await send(request, delegate: DropAuthorization()), as: UTF8.self))
            return tail.isEmpty ? .failed : .text(tail)
        } catch let failure as Failure where failure.status == 403 {
            // A used-up rate limit is also a 403.
            return rateLimit.withLock { $0?.remaining } == 0 ? .failed : .needsPermission
        } catch let failure as Failure where failure.status == 404 || failure.status == 410 {
            return .gone
        } catch {
            return Task.isCancelled ? nil : .failed
        }
    }

    /// From ".../owner/name/actions/runs/1/job/2"; other CI services link elsewhere.
    public static func jobID(_ url: URL?, repo: String) -> Int? {
        guard let url, url.host() == "github.com" else { return nil }
        let parts = url.path().split(separator: "/")
        guard parts.count == 7, "\(parts[0])/\(parts[1])" == repo, parts[2] == "actions", parts[5] == "job" else { return nil }
        return Int(parts[6])
    }

    /// GitHub sends the log from a storage host, which must never see the token.
    final class DropAuthorization: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            request.url.map { URLRequest(url: $0) }
        }
    }

    /// The lines up to the last error. The end of a log is only clean-up.
    static func logTail(_ log: String, limit: Int = 30) -> String {
        var inCommand = false
        let lines = log.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).compactMap { raw -> String? in
            // Each line starts with a timestamp.
            var line = raw.drop { $0 != " " }.dropFirst()
            if !(raw.dropFirst().first?.isNumber ?? false) { line = raw }
            // A step opens with its command and environment, which say nothing about the failure.
            if line.hasPrefix("##[group]Run ") { inCommand = true }
            if line.hasPrefix("##[endgroup]") { inCommand = false; return nil }
            return inCommand ? nil : String(line)
        }
        let end = lines.lastIndex { $0.hasPrefix("##[error]") } ?? lines.lastIndex { !$0.isEmpty } ?? -1
        let excerpt = lines.prefix(end + 1)
        // Keep the first exception even when cleanup buries it under more errors.
        var selected = Array(excerpt.suffix(limit))
        if limit >= 6, let start = excerpt.firstIndex(where: { $0.contains("Traceback (most recent call last)") }) {
            let trace = excerpt[start...].prefix(while: { !$0.hasPrefix("##[error]") })
            if let root = trace.dropFirst().firstIndex(where: { !$0.isEmpty && $0.first?.isWhitespace == false }),
               start < excerpt.count - limit {
                selected = [lines[start]] + Array(lines[(start+1)...root].suffix(limit - 3)) + ["…", lines[end]]
            }
        }
        return selected.map {
            $0.replacing(/\u{1B}\[[0-9;]*[A-Za-z]|##\[[a-z]+\]/, with: "").prefix(300).description
        }.joined(separator: "\n")
    }

    /// `repository(…)` for "owner/name".
    static func repositoryField(_ repo: String) throws -> String {
        let parts = repo.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw Failure("Not a repository name.") }
        // A JSON string is also a GraphQL string, safely quoted.
        let quoted = try parts.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        return "repository(owner: \(quoted[0]), name: \(quoted[1]))"
    }

    /// Asked only for the repository you are looking at, like the failure reasons.
    public static func releases(_ repo: String, token: Token) async throws -> ReleaseHistory {
        // shortcut: the newest 20 releases and 30 files each, page through them if someone needs older totals.
        let query = "query { \(try repositoryField(repo)) { releases(first: 20, orderBy: {field: CREATED_AT, direction: DESC}) { totalCount nodes { tagName url publishedAt isDraft isPrerelease releaseAssets(first: 30) { nodes { name downloadCount } } } } } }"
        return try parseReleases(await graphQL(query, cursor: nil, token: token))
    }

    static func parseReleases(_ data: Data) throws -> ReleaseHistory {
        let reply = try JSONDecoder().decode(Reply<ReleasesData>.self, from: data)
        guard reply.errors?.isEmpty ?? true, let found = reply.data?.repository?.releases else {
            throw Failure(reply.errors?.first?.message ?? "GitHub sent no data.")
        }
        let nodes = found.nodes.compactMap { $0 }
        let drafts = nodes.filter { $0.isDraft == true }.count
        return ReleaseHistory(total: found.totalCount - drafts, recent: nodes.filter { $0.isDraft != true }.map(\.release))
    }

    /// Asked only for the pull request you are looking at: for all of them, GitHub can time out on busy repositories.
    public static func changeSize(_ pr: PullRequest, token: Token) async throws -> ChangeSize {
        let query = "query { \(try repositoryField(pr.repo)) { pullRequest(number: \(pr.number)) { additions deletions changedFiles commits(last: 1) { nodes { commit { statusCheckRollup { state contexts(first: 100) { nodes { ... on CheckRun { id name conclusion detailsUrl } ... on StatusContext { context state targetUrl } } } } } } } } } }"
        return try parseChangeSize(await graphQL(query, cursor: nil, token: token))
    }

    static func parseChangeSize(_ data: Data) throws -> ChangeSize {
        let reply = try JSONDecoder().decode(Reply<ChangeSizeData>.self, from: data)
        guard let found = reply.data?.repository?.pullRequest else {
            throw Failure(reply.errors?.first?.message ?? "GitHub sent no data.")
        }
        var size = ChangeSize(additions: found.additions, deletions: found.deletions, files: found.changedFiles)
        let rollup = found.commits?.nodes.compactMap { $0 }.first?.commit.statusCheckRollup
        size.failedChecks = rollup?.contexts?.nodes.compactMap { $0?.check }.filter { $0.state == .failing }
        return size
    }

    private static func graphQL(_ query: String, cursor: String?, token: Token) async throws -> Data {
        struct Body: Encodable {
            let query: String
            let variables: [String: String]
        }
        var request = URLRequest(url: URL(string: "https://api.github.com/graphql")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token.access)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Body(query: query, variables: cursor.map { ["cursor": $0] } ?? [:]))
        return try await send(request)
    }

    // MARK: Translation

    static func parseRepos(_ data: Data) throws -> (account: String, avatar: URL?, repos: [Repo], next: String?) {
        let reply = try JSONDecoder().decode(Reply<ReposData>.self, from: data)
        let errors = reply.errors ?? []
        // A refusal inside one repository only marks that repository. Anything else means the answer has holes.
        if let other = errors.first(where: { $0.repoIndex == nil }) { throw Failure(other.message) }
        guard let viewer = reply.data?.viewer else { throw Failure("GitHub sent no data.") }
        let refused = Set(errors.filter(\.isAboutAlerts).compactMap(\.repoIndex))
        let refusedStars = Set(errors.filter { $0.isAbout("stargazerCount") }.compactMap(\.repoIndex))
        let refusedForks = Set(errors.filter { $0.isAbout("forkCount") }.compactMap(\.repoIndex))
        // Missing check names or counts lose detail, not the answer.
        let incomplete = Set(errors.filter { !$0.isAboutAlerts && !$0.isAboutOneCheck && !$0.isAboutCounts }.compactMap(\.repoIndex))
        let repos = try viewer.repositories.nodes.enumerated().map { index, node in
            guard let node else { throw Failure("GitHub left out a repository.") }
            var alerts = Alerts.unavailable
            var advisories: [Advisory] = []
            // With alerts turned off GitHub can still answer "0", which is not the same as safe.
            if node.hasVulnerabilityAlertsEnabled == true, !refused.contains(index), let found = node.vulnerabilityAlerts {
                let worst = found.nodes.compactMap { severity($0?.securityVulnerability.severity) }.max()
                alerts = .open(count: found.totalCount, worst: worst)
                advisories = self.advisories(found.nodes)
            }
            let commit = node.defaultBranchRef?.target
            let contexts = commit?.statusCheckRollup?.contexts
            let runs = contexts?.nodes.compactMap { $0?.check } ?? []
            let date = commit?.committedDate.flatMap { ISO8601DateFormatter().date(from: $0) }
            var repo = Repo(id: node.nameWithOwner, url: node.url,
                        defaultBranch: node.defaultBranchRef?.name ?? "main",
                        checks: checks(commit?.statusCheckRollup?.state),
                        alerts: alerts,
                        pullRequests: node.pullRequests.nodes.compactMap { $0?.pullRequest(account: viewer.login) },
                        checkRuns: runs,
                        hasAllChecks: contexts.map { $0.pageInfo?.hasNextPage != true && $0.nodes.count == runs.count } ?? false,
                        lastCommit: commit?.messageHeadline,
                        lastCommitDate: date,
                        failingSince: date,
                        isIncomplete: incomplete.contains(index),
                        advisories: advisories,
                        // GitHub's "latest" leaves out pre-releases, which may be all there is.
                        latestRelease: (node.latestRelease ?? node.newest?.nodes.compactMap { $0 }.first { $0.isDraft != true })?.release,
                        unlistedPullRequests: max(0, (node.pullRequests.totalCount ?? 0) - node.pullRequests.nodes.count),
                        stars: refusedStars.contains(index) ? nil : node.stargazerCount,
                        forks: refusedForks.contains(index) ? nil : node.forkCount)
            if refused.contains(index) {
                repo.alertProblem = "GitHub returned an alert query error. Check Dependabot alerts read access."
            } else if node.hasVulnerabilityAlertsEnabled == false {
                repo.alertProblem = "Dependabot alerts are disabled. A repository administrator can enable them in GitHub security settings."
            }
            return repo
        }
        let page = viewer.repositories.pageInfo
        return (viewer.login, viewer.avatarUrl, repos, page.hasNextPage ? page.endCursor : nil)
    }

    private static func advisories(_ nodes: [ReposData.Alert?]) -> [Advisory] {
        nodes.compactMap { alert in
            guard let alert, let package = alert.securityVulnerability.package else { return nil }
            return Advisory(package: package.name, summary: alert.securityAdvisory?.summary ?? "",
                            severity: severity(alert.securityVulnerability.severity),
                            fixedIn: alert.securityVulnerability.firstPatchedVersion?.identifier, ecosystem: package.ecosystem,
                            number: alert.number, created: alert.createdAt.flatMap { ISO8601DateFormatter().date(from: $0) })
        }
    }

    static func parseAlertPage(_ data: Data) throws -> (advisories: [Advisory], next: String?) {
        let reply = try JSONDecoder().decode(Reply<AlertsData>.self, from: data)
        guard reply.errors?.isEmpty ?? true, let found = reply.data?.repository?.vulnerabilityAlerts else {
            throw Failure(reply.errors?.first?.message ?? "GitHub sent no data.")
        }
        return (advisories(found.nodes), found.pageInfo?.hasNextPage == true ? found.pageInfo?.endCursor : nil)
    }

    /// The repository with every alert, for one with more than the main query carries.
    /// Left as it was, and shown as not all read, if GitHub cannot be asked.
    private static func readingAllAlerts(_ repo: Repo, token: Token) async throws -> Repo {
        do {
            let query = "query($cursor: String) { \(try repositoryField(repo.id)) { vulnerabilityAlerts(states: OPEN, first: 100, after: $cursor) { pageInfo { hasNextPage endCursor } \(alertFields) } } }"
            var all: [Advisory] = []
            var cursor: String?
            repeat {
                let page = try parseAlertPage(await graphQL(query, cursor: cursor, token: token))
                all += page.advisories
                cursor = page.next
            } while cursor != nil
            var repo = repo
            repo.advisories = all
            repo.alerts = .open(count: repo.alerts.count, worst: all.compactMap(\.severity).max())
            return repo
        } catch is SignedOut {
            throw SignedOut()
        } catch {
            return repo
        }
    }

    /// nil when any part is missing: a partial inbox must not read as "nothing waiting".
    static func parseInbox(_ data: Data, account: String) -> Inbox? {
        guard let reply = try? JSONDecoder().decode(Reply<InboxData>.self, from: data),
              reply.errors?.isEmpty ?? true, let found = reply.data else { return nil }
        return Inbox(reviewRequests: found.reviews.nodes.compactMap { $0?.pullRequest(account: account) },
                     reviewRequestCount: found.reviews.issueCount,
                     mineElsewhere: found.elsewhere.nodes.compactMap { $0?.pullRequest(account: account) })
    }

    /// nil when missing or refused: unavailable issues must not read as zero.
    static func parseIssues(_ data: Data) -> (issues: [Issue], count: Int)? {
        guard let reply = try? JSONDecoder().decode(Reply<IssuesData>.self, from: data),
              reply.errors?.isEmpty ?? true, let found = reply.data?.unanswered else { return nil }
        return (found.nodes.compactMap { $0?.issue }, found.issueCount)
    }

    struct Installation: Decodable {
        struct Account: Decodable { var login: String }
        var account: Account?
        var permissions: [String: String]?

        var canReadIssues: Bool {
            permissions?["issues"] == "read" || permissions?["issues"] == "write"
        }
    }

    struct InstallationsPage: Decodable {
        var totalCount: Int
        var installations: [Installation]
    }

    static func parseInstallations(_ data: Data) throws -> InstallationsPage {
        try decoder.decode(InstallationsPage.self, from: data)
    }

    /// True only when the user's own installations all grant "issues" (or the user has no own repos).
    static func canReadIssues(in pages: [InstallationsPage], account: String, repos: [Repo]) -> Bool {
        guard let totalCount = pages.last?.totalCount else { return false }
        let all = pages.flatMap(\.installations)
        guard all.count >= totalCount else { return false }
        let matching = all.filter { $0.account?.login.caseInsensitiveCompare(account) == .orderedSame }
        if !matching.isEmpty { return matching.allSatisfy(\.canReadIssues) }
        return !repos.contains { $0.owner.caseInsensitiveCompare(account) == .orderedSame }
    }

    private static func canReadIssues(account: String, repos: [Repo], token: Token) async throws -> Bool {
        var pages: [InstallationsPage] = []
        var fetched = 0
        var totalCount = 0
        var page = 1
        repeat {
            var request = URLRequest(url: URL(string: "https://api.github.com/user/installations?per_page=100&page=\(page)")!)
            request.setValue("Bearer \(token.access)", forHTTPHeaderField: "Authorization")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let parsed = try parseInstallations(try await send(request))
            pages.append(parsed)
            fetched += parsed.installations.count
            totalCount = parsed.totalCount
            page += 1
            if parsed.installations.isEmpty { break }
        } while fetched < totalCount
        return canReadIssues(in: pages, account: account, repos: repos)
    }

    static func checks(_ state: String?) -> CheckState {
        switch state {
        case "SUCCESS": .passing
        case "FAILURE", "ERROR": .failing
        case "PENDING", "EXPECTED": .running
        default: .none
        }
    }

    private static func severity(_ name: String?) -> Severity? {
        switch name {
        case "LOW": .low
        case "MODERATE": .moderate
        case "HIGH": .high
        case "CRITICAL": .critical
        default: nil
        }
    }
}

// MARK: GitHub's JSON

private struct Reply<Content: Decodable>: Decodable {
    var data: Content?
    var errors: [GraphQLError]?
}

private struct GraphQLError: Decodable {
    var message: String
    var path: [PathPart]?

    var isAboutAlerts: Bool { isAbout("vulnerabilityAlerts") || isAbout("hasVulnerabilityAlertsEnabled") }
    var isAboutCounts: Bool { isAbout("stargazerCount") || isAbout("forkCount") }
    func isAbout(_ field: String) -> Bool { path?.contains { $0.text == field } ?? false }
    /// Inside one item of the check list. A refusal of the whole list also takes the check state with it.
    var isAboutOneCheck: Bool {
        guard let path, let list = path.firstIndex(where: { $0.text == "contexts" }) else { return false }
        return path.count > list + 2
    }
    /// In ["viewer", "repositories", "nodes", 3, …] this is 3. A refusal of the whole node has nothing after it.
    var repoIndex: Int? {
        guard let path, path.count > 4, path[1].text == "repositories" else { return nil }
        return Int(path[3].text)
    }
}

private struct PathPart: Decodable {
    var text: String
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        text = try (try? value.decode(Int.self)).map(String.init) ?? value.decode(String.self)
    }
}

private struct Nodes<Node: Decodable>: Decodable { var nodes: [Node?] }
private struct Rollup: Decodable {
    var state: String
    var contexts: Contexts?
}
private struct Contexts: Decodable {
    struct Page: Decodable { var hasNextPage: Bool }
    var pageInfo: Page?
    var nodes: [Context?]
}
private struct CommitNode: Decodable {
    var committedDate: String?
    var messageHeadline: String?
    var statusCheckRollup: Rollup?
}

/// A check run has name and conclusion; a commit status has context and state.
private struct Context: Decodable {
    var id: String?
    var name: String?
    var conclusion: String?
    var detailsUrl: String?
    var context: String?
    var state: String?
    var targetUrl: String?

    var check: Check? {
        guard let title = name ?? context else { return nil }
        let result: CheckState = switch conclusion ?? state {
        // A check run has no conclusion until it finishes.
        case nil, "PENDING", "EXPECTED": .running
        case "SUCCESS", "NEUTRAL", "SKIPPED": .passing
        case "FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "STARTUP_FAILURE", "ACTION_REQUIRED": .failing
        default: .none
        }
        // Any CI service can set this link, so only web pages are opened.
        let url = (detailsUrl ?? targetUrl).flatMap { URL(string: $0) }
        return Check(name: title, id: id, url: url?.scheme == "https" ? url : nil, state: result)
    }
}

private struct PRNode: Decodable {
    struct Author: Decodable { var login: String }
    struct Repository: Decodable { var nameWithOwner: String }
    struct Wrapper: Decodable { var commit: CommitNode }

    var number: Int
    var title: String?
    var url: URL
    var mergeable: String?
    var reviewDecision: String?
    var isDraft: Bool?
    var updatedAt: String?
    var headRefName: String?
    var baseRefName: String?
    var author: Author?
    var repository: Repository
    var commits: Nodes<Wrapper>

    func pullRequest(account: String) -> PullRequest {
        PullRequest(repo: repository.nameWithOwner, number: number, url: url,
                    isMine: author?.login == account,
                    isDependencyUpdate: ["dependabot", "renovate"].contains(author?.login),
                    checks: GitHub.checks(commits.nodes.first??.commit.statusCheckRollup?.state),
                    hasConflicts: mergeable == "CONFLICTING",
                    changesRequested: reviewDecision == "CHANGES_REQUESTED",
                    title: title ?? "", author: author?.login ?? "",
                    isDraft: isDraft ?? false, isApproved: reviewDecision == "APPROVED",
                    updated: updatedAt.flatMap { ISO8601DateFormatter().date(from: $0) },
                    branch: headRefName ?? "", base: baseRefName ?? "")
    }
}

private struct ReposData: Decodable {
    struct Viewer: Decodable {
        var login: String
        var avatarUrl: URL?
        var repositories: Repositories
    }
    struct Repositories: Decodable {
        var pageInfo: PageInfo
        var nodes: [RepoNode?]
    }
    struct PageInfo: Decodable {
        var hasNextPage: Bool
        var endCursor: String?
    }
    struct RepoNode: Decodable {
        var nameWithOwner: String
        var url: URL
        var hasVulnerabilityAlertsEnabled: Bool?
        var stargazerCount: Int?
        var forkCount: Int?
        var vulnerabilityAlerts: AlertList?
        var defaultBranchRef: Branch?
        var latestRelease: ReleaseNode?
        var newest: Nodes<ReleaseNode>?
        var pullRequests: PullRequests
    }
    struct PullRequests: Decodable {
        var totalCount: Int?
        var nodes: [PRNode?]
    }
    struct AlertList: Decodable {
        var pageInfo: PageInfo?
        var totalCount: Int
        var nodes: [Alert?]
    }
    struct Alert: Decodable {
        var createdAt: String?
        var number: Int?
        struct Vulnerability: Decodable {
            struct Package: Decodable {
                var name: String
                var ecosystem: String?
            }
            struct Version: Decodable { var identifier: String }
            var severity: String
            var package: Package?
            var firstPatchedVersion: Version?
        }
        struct Details: Decodable { var summary: String }
        var securityVulnerability: Vulnerability
        var securityAdvisory: Details?
    }
    struct Branch: Decodable {
        var name: String
        var target: CommitNode?
    }
    var viewer: Viewer
}

private struct AlertsData: Decodable {
    struct Repository: Decodable { var vulnerabilityAlerts: ReposData.AlertList? }
    var repository: Repository?
}

private struct ReleaseNode: Decodable {
    struct Asset: Decodable {
        var name: String
        var downloadCount: Int
    }
    var tagName: String
    var url: URL
    var publishedAt: String?
    var isDraft: Bool?
    var isPrerelease: Bool?
    var releaseAssets: Nodes<Asset>?

    var release: Release {
        Release(tag: tagName, url: url, date: publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) },
                isPrerelease: isPrerelease ?? false,
                files: releaseAssets?.nodes.compactMap { $0 }.map { Release.File(name: $0.name, downloads: $0.downloadCount) } ?? [])
    }
}

private struct ReleasesData: Decodable {
    struct Repository: Decodable {
        struct List: Decodable {
            var totalCount: Int
            var nodes: [ReleaseNode?]
        }
        var releases: List
    }
    var repository: Repository?
}

private struct ChangeSizeData: Decodable {
    struct Repository: Decodable {
        struct Size: Decodable {
            var additions: Int
            var deletions: Int
            var commits: Nodes<PRNode.Wrapper>?
            var changedFiles: Int
        }
        var pullRequest: Size?
    }
    var repository: Repository?
}

private struct ReasonsData: Decodable {
    struct Node: Decodable {
        struct Step: Decodable {
            var name: String
            var conclusion: String?
        }
        struct Annotation: Decodable {
            var message: String
            var annotationLevel: String?
        }
        var id: String?
        var steps: Nodes<Step>?
        var annotations: Nodes<Annotation>?
    }
    var nodes: [Node?]
}

private struct InboxData: Decodable {
    struct Search: Decodable {
        var issueCount: Int
        var nodes: [PRNode?]
    }
    var reviews: Search
    var elsewhere: Search
}

private struct IssueNode: Decodable {
    struct Author: Decodable { var login: String }
    struct Repository: Decodable { var nameWithOwner: String }

    var number: Int
    var title: String?
    var url: URL
    var createdAt: String?
    var author: Author?
    var repository: Repository

    var issue: Issue {
        Issue(repo: repository.nameWithOwner, number: number, title: title ?? "", url: url,
              author: author?.login ?? "", created: createdAt.flatMap { ISO8601DateFormatter().date(from: $0) })
    }
}

private struct IssuesData: Decodable {
    struct Search: Decodable {
        var issueCount: Int
        var nodes: [IssueNode?]
    }
    var unanswered: Search?
}
