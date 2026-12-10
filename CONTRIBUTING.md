# Contributing

## Layout

| Path | What lives there | Rule |
|---|---|---|
| `Sources/RepolarkCore` | Common model and rules | No UI, no network, nothing specific to one service |
| `Sources/Repolark` | SwiftUI menu bar app | Draws what Core decides; no rules of its own |
| `Tests/RepolarkCoreTests` | Tests for every rule | A rule change comes with a test |
| `docs/` | Design and decisions | Update `decisions.md` when you change course |

A new service becomes its own target that returns a `Snapshot`. Nothing else should need to change.

## Build and test

Needs macOS 14 or later and Xcode (the Command Line Tools alone cannot run the tests).

    swift test
    scripts/build-app.sh
    open .build/app/Repolark.app --args --demo

## Changes

Work on a branch (`feature/…`, `fix/…`, `docs/…`, `chore/…`) and open a pull request. CI must pass.
