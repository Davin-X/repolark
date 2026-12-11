import Foundation
import RepolarkCore

/// Device flow sign-in and the one fetch that becomes a `Snapshot`. Read-only.
public enum GitHub {
    /// Public by design: the device flow has no client secret.
    static let clientID = "Iv23liY7HUddgqsYHh0J"

    // Ephemeral, so GitHub's answers are not cached on disk. (UserDefaults still keeps the names of seen breakage.)
    private static let session = URLSession(configuration: .ephemeral)

    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ message: String) { errorDescription = message }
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

    private static func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SignedOut() }
        guard status == 200 else { throw Failure("GitHub answered with error \(status).") }
        return data
    }

    // MARK: Fetch

    private static let reposQuery = """
    query($cursor: String) { viewer { login avatarUrl(size: 96)
      repositories(first: 50, after: $cursor, affiliations: [OWNER, ORGANIZATION_MEMBER], ownerAffiliations: [OWNER, ORGANIZATION_MEMBER], isArchived: false, orderBy: {field: PUSHED_AT, direction: DESC}) {
        pageInfo { hasNextPage endCursor }
        nodes { nameWithOwner url hasVulnerabilityAlertsEnabled
          vulnerabilityAlerts(states: OPEN, first: 100) { totalCount nodes { securityVulnerability { severity } } }
          defaultBranchRef { name target { ... on Commit { committedDate messageHeadline statusCheckRollup { state
            contexts(first: 50) { pageInfo { hasNextPage } nodes { ... on CheckRun { name conclusion detailsUrl } ... on StatusContext { context state targetUrl } } }
          } } } }
          pullRequests(states: OPEN, first: 20, orderBy: {field: UPDATED_AT, direction: DESC}) { nodes { \(prFields) } }
        }
      }
    } }
    """

    private static let inboxQuery = """
    query {
      reviews: search(type: ISSUE, first: 100, query: "is:open is:pr archived:false review-requested:@me") { issueCount nodes { ... on PullRequest { \(prFields) } } }
      elsewhere: search(type: ISSUE, first: 100, query: "is:open is:pr archived:false author:@me -user:@me") { issueCount nodes { ... on PullRequest { \(prFields) } } }
    }
    """

    private static let prFields = """
    number title url mergeable reviewDecision author { login } repository { nameWithOwner } \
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

        var inbox: Inbox?
        do {
            inbox = parseInbox(try await graphQL(inboxQuery, cursor: nil, token: token), account: account)
        } catch is SignedOut {
            throw SignedOut()
        } catch {
            // The repositories are still worth showing; the menu says reviews were not checked.
        }
        return Snapshot(account: account, repos: repos, inbox: inbox, avatar: avatar)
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
        // Missing check names lose detail, not the answer.
        let incomplete = Set(errors.filter { !$0.isAboutAlerts && !$0.isAboutOneCheck }.compactMap(\.repoIndex))
        let repos = try viewer.repositories.nodes.enumerated().map { index, node in
            guard let node else { throw Failure("GitHub left out a repository.") }
            var alerts = Alerts.unavailable
            // With alerts turned off GitHub can still answer "0", which is not the same as safe.
            if node.hasVulnerabilityAlertsEnabled == true, !refused.contains(index), let found = node.vulnerabilityAlerts {
                let worst = found.nodes.compactMap { severity($0?.securityVulnerability.severity) }.max()
                alerts = .open(count: found.totalCount, worst: worst)
            }
            let commit = node.defaultBranchRef?.target
            let contexts = commit?.statusCheckRollup?.contexts
            let runs = contexts?.nodes.compactMap { $0?.check } ?? []
            let date = commit?.committedDate.flatMap { ISO8601DateFormatter().date(from: $0) }
            return Repo(id: node.nameWithOwner, url: node.url,
                        defaultBranch: node.defaultBranchRef?.name ?? "main",
                        checks: checks(commit?.statusCheckRollup?.state),
                        alerts: alerts,
                        pullRequests: node.pullRequests.nodes.compactMap { $0?.pullRequest(account: viewer.login) },
                        checkRuns: runs,
                        hasAllChecks: contexts.map { $0.pageInfo?.hasNextPage != true && $0.nodes.count == runs.count } ?? false,
                        lastCommit: commit?.messageHeadline,
                        lastCommitDate: date,
                        failingSince: date,
                        isIncomplete: incomplete.contains(index))
        }
        let page = viewer.repositories.pageInfo
        return (viewer.login, viewer.avatarUrl, repos, page.hasNextPage ? page.endCursor : nil)
    }

    /// nil when any part is missing: a partial inbox must not read as "nothing waiting".
    static func parseInbox(_ data: Data, account: String) -> Inbox? {
        guard let reply = try? JSONDecoder().decode(Reply<InboxData>.self, from: data),
              reply.errors?.isEmpty ?? true, let found = reply.data else { return nil }
        return Inbox(reviewRequests: found.reviews.nodes.compactMap { $0?.pullRequest(account: account) },
                     reviewRequestCount: found.reviews.issueCount,
                     mineElsewhere: found.elsewhere.nodes.compactMap { $0?.pullRequest(account: account) })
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
        return Check(name: title, url: url?.scheme == "https" ? url : nil, state: result)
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
                    title: title ?? "", author: author?.login ?? "")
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
        var vulnerabilityAlerts: AlertList?
        var defaultBranchRef: Branch?
        var pullRequests: Nodes<PRNode>
    }
    struct AlertList: Decodable {
        var totalCount: Int
        var nodes: [Alert?]
    }
    struct Alert: Decodable {
        struct Vulnerability: Decodable { var severity: String }
        var securityVulnerability: Vulnerability
    }
    struct Branch: Decodable {
        var name: String
        var target: CommitNode?
    }
    var viewer: Viewer
}

private struct InboxData: Decodable {
    struct Search: Decodable {
        var issueCount: Int
        var nodes: [PRNode?]
    }
    var reviews: Search
    var elsewhere: Search
}
