# Decisions

**Decided** = agreed. **Proposed** = recommended, change it if you disagree. **Open** = needs an answer.

| # | Decision | Status | Why |
|---|---|---|---|
| 1 | The name is Repolark | Decided | Short; no GitHub repo used it when checked |
| 2 | Native Mac app in SwiftUI | Proposed | Smaller than a web wrapper, proper menu bar and notifications |
| 3 | Menu bar first, window second | Proposed | The question is "does anything need me?" |
| 4 | Read-only | Proposed | Easier to trust; less damage if a token leaks |
| 5 | No server, no telemetry | Proposed | Nothing to run, nothing to leak |
| 6 | GitHub first, then GitLab, then Bitbucket | Proposed | One provider done well proves the model |
| 7 | GitHub App with device flow | Proposed, needs the spike | Narrower access than the OAuth `repo` scope, which can also write |
| 8 | Unknown alerts are never shown as zero | Proposed | A false "healthy" is the worst failure |
| 9 | macOS 14 or later | Proposed | Same as the prototype |
| 10 | Swift package: a UI-free core and a thin app | Proposed | Rules are testable; a new service touches nothing else |
| 11 | The logo is Branch Wing (`assets/AppIcon.png`) | Decided | Reads clearly even when small |

## Open

| # | Question | Recommendation |
|---|---|---|
| B | Free or paid? Open source or closed? | Free and open source: people can check what it does with their token |
| C | License, if open source | MIT |
| D | Direct download or Mac App Store | Direct download first |
| E | Pay for an Apple Developer account (99 USD a year) | Yes, before release; needed for notarization |
| F | Trademark and App Store check on the name | Do it before release; only GitHub and domains were checked |
| G | Register a domain | Optional, after F |
| H | Bundle identifier (now the placeholder `app.repolark.dev`) | Settle after G, before any release: saved tokens and permissions are tied to it |
