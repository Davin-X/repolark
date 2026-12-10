import Foundation
import RepolarkCore

extension Snapshot {
    /// Made-up repositories, for working on the screens: `Repolark --demo`.
    static var demo: Snapshot {
        func url(_ path: String) -> URL { URL(string: "https://github.com/octocat/\(path)")! }
        return Snapshot(account: "octocat", repos: [
            Repo(id: "octocat/api-server", url: url("api-server"), checks: .failing, alerts: .zero,
                 checkRuns: [Check(name: "lint"), Check(name: "e2e"), Check(name: "build", state: .passing)],
                 lastCommit: "Add rate limiting", lastCommitDate: Date().addingTimeInterval(-3 * 86400),
                 failingSince: Date().addingTimeInterval(-3 * 86400)),
            Repo(id: "octocat/cli", url: url("cli"), checks: .passing, alerts: .open(count: 2, worst: .low), pullRequests: [
                PullRequest(repo: "octocat/cli", number: 12, url: url("cli/pull/12"), isDependencyUpdate: true, checks: .passing),
                PullRequest(repo: "octocat/cli", number: 9, url: url("cli/pull/9"), checks: .failing,
                            title: "Add a --json flag", author: "hubot"),
            ]),
            Repo(id: "octocat/web", url: url("web"), checks: .passing, alerts: .open(count: 2, worst: .high)),
            Repo(id: "octocat/mobile", url: url("mobile"), checks: .running),
            Repo(id: "octocat/docs-site", url: url("docs-site"), checks: .passing, alerts: .zero),
            Repo(id: "octocat/design-system", url: url("design-system"), checks: .passing, alerts: .zero),
            Repo(id: "octocat/infra", url: url("infra"), checks: .passing, alerts: .zero),
        ], inbox: Inbox(reviewRequests: [PullRequest(repo: "octocat/docs", number: 7, url: url("docs/pull/7"),
                                                      title: "Rewrite the install guide", author: "hubot")]))
    }
}
