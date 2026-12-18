# Repolark design

## 1. Concept

**Problem.** If you look after many repositories, breakage hides. A main branch stays red for weeks, a critical alert sits unread, a review request gets lost in email.

**Answer.** One glance at the menu bar: does anything need me, and what?

**For** solo developers and small teams with roughly 5 to 100 repositories.

**Principles**

1. Quiet by default. The badge counts only what needs action now.
2. Never show a false "healthy". Unknown is shown as unknown.
3. Read-only. The app never changes anything in your repositories.
4. Private. No server of ours, no telemetry. The app talks only to the services you connect.
5. Small. Menu bar first; the window is optional.

## 2. Features

A working prototype already does everything marked MVP, for GitHub only.

| Feature | When |
|---|---|
| Menu bar badge: broken repos plus review requests | MVP |
| Popover with Broken, Running, Waiting on you | MVP |
| Failing checks on the default branch | MVP |
| Security alerts by severity | MVP |
| Your pull requests with conflicts, failing checks or requested changes | MVP |
| Dependency update pull requests, collapsed into one line | MVP |
| Unanswered issues on your repositories (read-only Issues access) | MVP |
| Notification when something newly breaks | MVP |
| Mute a repository | MVP |
| Dashboard window: profile panel, filters, repos grouped by state | MVP |
| Sign in from the app, no command line tool needed | MVP (new) |
| Releases and download counts | Later |
| GitLab and Bitbucket | Later |
| Several accounts at once | Later |
| Snooze, quiet hours, ignore a single check | Later |

"Ignore a single check" matters: an informational CI job that fails should not turn a repo red forever.

**Not planned:** merging, reviewing or re-running builds from the app; a web or phone version; team analytics; AI summaries.

## 3. States

| State | Meaning |
|---|---|
| Broken | Default branch checks fail, or a high or critical alert is open |
| Check | A lower alert, or an open pull request has conflicts or failing checks |
| PRs open | Open pull requests, nothing wrong |
| Running | Checks are running |
| Healthy | Checks pass, and alerts are known to be zero |
| Alerts unknown | Checks pass, but alerts could not be read |
| No checks | The repo has no CI |

A branch that is red only because GitHub would not run its checks (failed payment or spending limit) stays Broken, but is shown and announced once per owner as a billing problem, not as broken code. For a failed Actions job, the details show the last lines before its error (read access to Actions); logs stay in memory only.

State is never shown by color alone: each one has a symbol and a word.

## 4. Screens

**Menu bar:** a small monochrome symbol and a count. A different symbol when the data could not be refreshed.

**Popover** (about 360 x 440)

    NEEDS YOU
      x  api-server      main failing 3 days · lint
      ↗  docs #7         review requested
    DEPENDENCY UPDATES
      3 updates          2 passing · 1 failing
    WORTH A LOOK
      !  cli             2 alerts
    ─────────────────────────────
    Refresh   Open dashboard   Quit

**Dashboard window:** left panel (avatar, totals, filters, theme); right side has the inbox, then "To fix or review", then healthy repos collapsed.

**First run:** choose a service, sign in, choose repositories, allow notifications.

## 5. Architecture

Native SwiftUI, macOS 14 or later.

    Provider (GitHub, GitLab, Bitbucket)
        → common model (Repo, Check, PullRequest, Alerts)
        → rules (state, badge, what is new)
        → menu bar, window, notifications

- Rules know nothing about any service. They are plain functions with tests.
- Each provider says what it can report. **Alerts are one of: a list, none, or unavailable.** "Unavailable" is displayed as such and never counts as zero.
- Tokens live in the Keychain. Cached data stays on the Mac.
- Refresh every 5 minutes (1 or 15 in Settings), every minute while something is running. Respect each service's rate limits.
- If a refresh fails, keep the last data and say how old it is.

## 6. Integrations

Nothing below has been tested yet. "Documented" means a source says so.

| | GitHub | GitLab | Bitbucket Cloud |
|---|---|---|---|
| Order | First | Second | Third |
| Proposed sign-in | GitHub App, device flow | OAuth device grant (17.1+, documented) | API token or OAuth 2.0 |
| CI status | Check and status rollup | Pipelines | Commit statuses, Pipelines |
| Pull requests | Yes | Merge requests | Yes |
| Security alerts | Dependabot alerts | Unconfirmed, may need a paid tier | None found; assume unavailable |

**GitHub**
- A user token is limited by both the app's permissions and the user's own ([docs](https://docs.github.com/en/enterprise-cloud@latest/rest/authentication/permissions-required-for-github-apps)).
- A GitHub App sees only repositories where it is installed, which adds a setup step.
- One user [reports](https://forum.cursor.com/t/cloud-agent-github-integration-cannot-read-dependabot-security-advisories/161371) that without the alerts permission, GraphQL returns zero alerts instead of an error. If true, the app must check the permission before trusting a zero.

**GitLab**
- The device grant is [documented](https://docs.gitlab.com/api/oauth2) from 17.1. Whether it accepts the read-only `read_api` scope is unconfirmed.

**Bitbucket**
- App passwords are [being replaced by API tokens](https://www.atlassian.com/blog/bitbucket/bitbucket-cloud-transitions-to-api-tokens-enhancing-security-with-app-password-deprecation). The [REST API](https://developer.atlassian.com/cloud/bitbucket/rest/intro/) accepts email plus token.
- Device flow and PKCE support are unconfirmed. A desktop app cannot keep an OAuth secret, so an API token may be the only clean option.

Self-hosted servers (GitHub Enterprise Server, self-managed GitLab, Bitbucket Data Center) are out of scope for now.

## 7. Plan

| Phase | Work | Done when |
|---|---|---|
| 1. Design | This document, name, logo | Open decisions are answered |
| 2. Spike | GitHub sign-in with a throwaway app | We know a read-only token returns checks and alerts, and what happens without permission |
| 3. MVP | Native app, GitHub only | It replaces the prototype for daily use |
| 4. Release | Signing, notarization, website | A stranger can install it and sign in |
| 5. More services | GitLab, then Bitbucket | Same screens, with unavailable data clearly marked |
