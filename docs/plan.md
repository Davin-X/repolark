# Plan: from status light to to-do list

Approved 2026-12-10. Milestones 1 and 2 are built.

## Direction

A to-do list for your repositories that empties itself when things get fixed. Each item says **what** is wrong, **why**, and **since when**. GitHub notifications are a stream you have to clear by hand.

## What is wrong today

- It says a repo is red, but not which check failed or for how long. Every link goes to a general page.
- Failing or conflicting pull requests in your repos that you did not write (Dependabot, contributors) are only a count, or not shown at all.
- Repos with only low alerts appear under "Broken".
- It refreshes every 5 minutes only: not on wake, not when you open it, not faster while checks run.
- Review requests count in the badge but send no notification.
- One refused field in GitHub's answer fails the whole refresh.
- If saving a renewed token to the Keychain fails, nothing says so, and the next launch cannot sign in.
- Settings crowd the bottom of the menu.

## Screens

Menu:

    (avatar) @you            3 need you · 21 repos

    NEEDS YOU
     ✕ api-server    main red 3 days · lint, e2e      ›
     ! web           1 critical alert                 ›
     ↗ docs #7       review requested                 ›
    DEPENDENCY UPDATES
     ⇡ 4 ready to merge · 2 failing                   ›
    WORTH A LOOK
     ! cli           2 low alerts                     ›
    ──────────────────────────────────────────────────
    Updated 10:42                  Dashboard   Refresh

Dashboard:

    Inbox      5 │ ✕ api-server  red 3d  │ api-server              [Mute]
    Broken     2 │ ! web         alert   │ main red since Monday 09:12
    Dependency 6 │ ↗ docs #7     review  │ Checks  ✕ lint  ✕ e2e  ✓ build
    PRs        9 │ ! cli         2 low   │ Alerts  none
    Healthy   11 │                       │ PRs     #12 update ✓  #9 conflict
    Muted      1 │                       │

## Milestones

Each one is usable on its own.

### 1. Tell me why

- A refused field marks that repo "unknown" instead of failing the refresh. Do this first.
- Failing check names, linking straight to the failed run, and "red since".
- New menu layout: Needs you, Dependency updates, Worth a look.
- Pull requests from Dependabot and contributors.
- Refresh on wake, on opening the menu, and every minute while checks run.
- Notify on new review requests.
- Warn when the Keychain save fails.

Done when: tests cover the new rules, including a refused field; checked live against your repos.

### 2. A dashboard you can work in

- Three columns: filters, list, details (checks, alerts, pull requests, last commit). Inbox opens first.
- Keyboard: arrows to move, Return opens on GitHub.
- A Settings window (⌘,) for Open at Login, muted repos and Sign Out.
- Ignore one check in one repo, so an optional job cannot keep it red.

Done when: an ignored check no longer turns a repo red; the dashboard works with the keyboard and VoiceOver.

### 3. Ready for other people

- License, GitHub repository, branch protection.
- Final bundle ID, Apple Developer ID signing and notarization (99 USD a year).

Done when: someone else can download it, open it without warnings and sign in.

## Not building

Merge, approve or re-run buttons (needs write access). GitLab or Bitbucket yet. Several accounts. Charts, analytics, AI summaries.

## To confirm while building

- All new data should fit the read-only permissions the app already has. Not yet tried against the API.
- What GitHub calls Dependabot in this API (`dependabot` or `dependabot[bot]`).
- Whether any repo you care about belongs to an organization; those are not listed today.
