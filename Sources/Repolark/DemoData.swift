import Foundation
import RepolarkCore
import RepolarkGitHub

extension Snapshot {
    /// Made-up repositories, for working on the screens: `Repolark --demo`.
    static var demoReasons: [String: FailureReason] {
        ["lint": FailureReason(step: "Run linter", messages: ["src/limit.js:14 'window' is assigned but never used"]),
 "e2e": FailureReason(step: "Run browser tests", messages: ["Timed out waiting for the sign-in button"]),
         "billing": FailureReason(messages: ["The job was not started because recent account payments have failed or your spending limit needs to be increased."])]
    }

    static var demoLogs: [String: GitHub.JobLog] {
        ["lint": .text("> eslint src\n\nsrc/limit.js\n  14:7  error  'window' is assigned but never used  no-unused-vars\n\n1 problem (1 error, 0 warnings)\nProcess completed with exit code 1."),
         "e2e": .needsPermission]
    }

    static var demoReleases: [String: ReleaseHistory] {
        func release(_ tag: String, daysAgo: Double, downloads: Int) -> Release {
            Release(tag: tag, url: URL(string: "https://github.com/octocat/docs-site/releases/tag/\(tag)")!,
                    date: Date().addingTimeInterval(-daysAgo * 86400),
                    files: [Release.File(name: "docs-\(tag).zip", downloads: downloads)])
        }
        return ["octocat/docs-site": ReleaseHistory(total: 2, recent: [
            release("v1.1.0", daysAgo: 2, downloads: 48), release("v1.0.0", daysAgo: 40, downloads: 310),
        ])]
    }

    static var demoChangeSizes: [URL: ChangeSize] {
        [URL(string: "https://github.com/octocat/cli/pull/12")!: ChangeSize(additions: 4, deletions: 4, files: 2),
         URL(string: "https://github.com/octocat/cli/pull/9")!: ChangeSize(additions: 120, deletions: 18, files: 6)]
    }

    static var demoDownloadLog: [String: [DownloadSample]] {
        func sample(_ daysAgo: Double, _ new: Int, _ old: Int) -> DownloadSample {
            DownloadSample(date: Date().addingTimeInterval(-daysAgo * 86400), counts: ["v1.1.0": new, "v1.0.0": old])
        }
        return ["octocat/docs-site": [sample(7.5, 0, 290), sample(1.5, 36, 308), sample(0, 48, 310)]]
    }

    /// As if you last looked before these changed.
    static var demoLooked: [String: Mark] {
        ["octocat/api-server": Mark(failing: false),
         "octocat/infra": Mark(failing: true),
         "octocat/docs-site": Mark(release: "v1.0.0", downloads: 346)]
    }

    static var demo: Snapshot {
        func url(_ path: String) -> URL { URL(string: "https://github.com/octocat/\(path)")! }
        return Snapshot(account: "octocat", repos: [
            Repo(id: "octocat/api-server", url: url("api-server"), checks: .failing, alerts: .zero,
                 checkRuns: [Check(name: "lint", id: "lint"), Check(name: "e2e", id: "e2e"), Check(name: "build", state: .passing)],
                 lastCommit: "Add rate limiting", lastCommitDate: Date().addingTimeInterval(-3 * 86400),
                 failingSince: Date().addingTimeInterval(-3 * 86400), stars: 42, forks: 7),
            Repo(id: "octocat/billing-api", url: url("billing-api"), checks: .failing, alerts: .zero,
                 checkRuns: [Check(name: "test", id: "billing")], stars: 12, forks: 3),
            Repo(id: "octocat/worker", url: url("worker"), checks: .failing, alerts: .zero,
                 checkRuns: [Check(name: "test", id: "billing")], stars: 8, forks: 1),
            Repo(id: "octocat/cli", url: url("cli"), checks: .passing, alerts: .open(count: 1, worst: .moderate), pullRequests: [
                PullRequest(repo: "octocat/cli", number: 12, url: url("cli/pull/12"), isDependencyUpdate: true, checks: .passing,
                            title: "Bump swift-argument-parser to 1.5", author: "dependabot", isApproved: true,
                            updated: Date().addingTimeInterval(-3600), branch: "dependabot/swift/argument-parser", base: "main"),
                PullRequest(repo: "octocat/cli", number: 9, url: url("cli/pull/9"), checks: .failing,
                            title: "Add a --json flag", author: "hubot",
                            updated: Date().addingTimeInterval(-2 * 86400), branch: "json-flag", base: "main"),
            ], checkRuns: [Check(name: "test", state: .passing)], advisories: [
                Advisory(package: "lodash", summary: "Prototype pollution", severity: .moderate, fixedIn: "4.17.20"),
            ], stars: 1240, forks: 86),
            Repo(id: "octocat/web", url: url("web"), checks: .passing, alerts: .open(count: 3, worst: .high),
                 checkRuns: [Check(name: "build", state: .passing)], advisories: [
                Advisory(package: "lodash", summary: "Command injection in template", severity: .high, fixedIn: "4.17.21"),
                Advisory(package: "lodash", summary: "Regular expression denial of service", severity: .moderate, fixedIn: "4.17.21"),
                Advisory(package: "request", summary: "Server-side request forgery", severity: .moderate),
            ], stars: 95, forks: 16),
            Repo(id: "octocat/mobile", url: url("mobile"), checks: .running,
                 checkRuns: [Check(name: "ios", state: .running)], stars: 0, forks: 0),
            Repo(id: "octocat/docs-site", url: url("docs-site"), checks: .passing, alerts: .zero,
                 checkRuns: [Check(name: "build", state: .passing)],
                 latestRelease: demoReleases["octocat/docs-site"]?.recent.first, stars: 64, forks: 11),
            Repo(id: "octocat/design-system", url: url("design-system"), checks: .passing, alerts: .zero,
                 checkRuns: [Check(name: "build", state: .passing)], stars: 310, forks: 29),
            Repo(id: "octocat/infra", url: url("infra"), checks: .passing, alerts: .zero,
                 checkRuns: [Check(name: "validate", state: .passing)]),
        ], inbox: Inbox(reviewRequests: [PullRequest(repo: "octocat/docs", number: 7, url: url("docs/pull/7"),
                                                      title: "Rewrite the install guide", author: "hubot")],
                        unansweredIssues: [
                            Issue(repo: "octocat/cli", number: 14,
                                  title: "Crash when --json is passed without a token",
                                  url: url("cli/issues/14"), author: "hubot",
                                  created: Date().addingTimeInterval(-2 * 86400)),
                            Issue(repo: "octocat/web", number: 3,
                                  title: "Broken link in footer on mobile",
                                  url: url("web/issues/3"), author: "monalisa",
                                  created: Date().addingTimeInterval(-5 * 3600)),
                        ]))
    }
}
