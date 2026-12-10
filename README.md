# Repolark

A Mac menu bar app that tells you first when something in your repositories needs you: a broken main branch, a serious security alert, a review request.

**Status: early.** The rules and the menu bar screen work with made-up data. Signing in to GitHub is not built yet.

## Try it

Needs macOS 14 or later and Xcode.

    scripts/build-app.sh
    open .build/app/Repolark.app --args --demo

## Docs

- [Design](docs/design.md): concept, features, screens, architecture, integrations, plan
- [Decisions](docs/decisions.md): what is decided, proposed and still open
- [Contributing](CONTRIBUTING.md): layout, build and test
- [Security](SECURITY.md)

The name is "repo" + "lark", the bird that sings first in the morning.
