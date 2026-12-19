# Repolark

A Mac menu bar app that tells you first when something in your repositories needs you: a broken main branch, a serious security alert, a review request, an unanswered issue.

![Repolark dashboard with made-up data: an inbox listing blocked and failing repositories, with the reason shown beside it](assets/dashboard.png)

**Status: early.** Sign in with GitHub from the menu bar. It notifies you when something newly breaks, and says so when checks are red only because a GitHub billing block kept them from running; right-click a repository to mute it. Click anything in the menu to see it in the dashboard. For a failed GitHub Actions run, the details show the log lines leading to the error, once you allow the GitHub App to read Actions; unanswered issues in your repositories need read access to Issues. Open Dashboard shows an inbox and every repository with its checks, alerts and pull requests; press Return to open one on GitHub, or ignore a check that should not turn a repository red. Settings (⌘,) has Appearance, Open at Login, muted repositories, ignored checks and Sign Out.

## Try it

Needs macOS 14 or later and Xcode.

    git clone https://github.com/Davin-X/repolark.git
    cd repolark
    scripts/build-app.sh
    ditto .build/app/Repolark.app /Applications/Repolark.app
    open /Applications/Repolark.app

Click the bird and sign in. To look around with made-up data instead, add `--args --demo`.
The app can only see repositories where its GitHub App is installed.

## Docs

- [Design](docs/design.md): concept, features, screens, architecture, integrations, plan
- [Decisions](docs/decisions.md): what is decided, proposed and still open
- [Contributing](CONTRIBUTING.md): layout, build and test
- [Security](SECURITY.md)

The name is "repo" + "lark", the bird that sings first in the morning.

## License

[MIT](LICENSE)

## Dashboard triage

- Open **Unavailable sources** to see what failed, the last recorded successful sync, and links to GitHub permissions. Retry refreshes the account. Release history has its own retry in repository details.
- The sidebar counts open security alerts in unmuted repositories. A plus means some counts are unavailable. A dash means no counts were readable. **Muted critical** lists muted repositories with known critical alerts.
- **Filters** combines the worst known repository alert severity, minimum age, repository substring and exact owner. Age uses the PR update, issue creation or release date. For repositories it uses the failure start, oldest known alert or last commit, in that order. With a severity selected it uses the oldest matching alert. Unknown dates are excluded by age filters.
- **Views** saves the section, search and filters locally for each GitHub login. Demo views are stored separately. In the inbox, **Snooze** applies to all matching items for one day or one week, including items below the fold.
- **Review queue** shows unmuted requests, including snoozed requests. Select a PR and choose **Load diff** for a preview of the first 64,000 bytes. For failing Actions jobs, the last pass is the previous successful run on the same workflow and branch. Python traceback excerpts highlight the first exception.
- **Releases** plots totals for tracked release assets. In-app warnings compare the latest day with the preceding six-day average. A spike needs at least 10 downloads and triple the average. A drop needs an average of at least 10 and a latest count at or below a third of that average. Warnings require comparable samples with the same release tags.
