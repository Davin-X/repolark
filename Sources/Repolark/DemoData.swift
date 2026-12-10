import Foundation
import RepolarkCore

extension Snapshot {
    /// Made-up repositories, for working on the screens: `Repolark --demo`.
    static var demo: Snapshot {
        func url(_ path: String) -> URL { URL(string: "https://github.com/octocat/\(path)")! }
        return Snapshot(account: "octocat", repos: [
            Repo(id: "octocat/api-server", url: url("api-server"), checks: .failing, alerts: .zero),
            Repo(id: "octocat/web", url: url("web"), checks: .passing, alerts: .open(count: 2, worst: .high)),
            Repo(id: "octocat/mobile", url: url("mobile"), checks: .running),
        ], inbox: Inbox(reviewRequests: [PullRequest(repo: "octocat/docs", number: 7, url: url("docs/pull/7"))]))
    }
}
