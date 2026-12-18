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
