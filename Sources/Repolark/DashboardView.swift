import Observation
import RepolarkCore
import SwiftUI

/// What you picked in the dashboard. Kept by the app, so it survives closing the window.
@MainActor @Observable final class Dashboard {
    var filter: RepoFilter? = .inbox
    var selection: String?
    var search = ""
}

/// One line of the middle column: an inbox item or a repository.
private struct Entry: Identifiable {
    let id: String
    let repo: String
    let url: URL
    let title: String
    let note: String
    let symbol: String
    let color: Color
    let label: String
}

struct DashboardView: View {
    let account: Account
    let dashboard: Dashboard
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var dashboard = dashboard
        let filter = dashboard.filter ?? .inbox
        let entries = entries(filter)
        // The first item is open until you pick one, so the details are never blank.
        let selected = entries.first { $0.id == dashboard.selection } ?? entries.first
        NavigationSplitView {
            List(RepoFilter.allCases, id: \.self, selection: $dashboard.filter) { filter in
                let count = count(filter)
                Label {
                    Text(title(filter))
                } icon: {
                    IconTile(symbol: symbol(filter), color: color(filter), size: 20, isSolid: true)
                        .opacity(count == 0 ? 0.45 : 1)
                }
                .badge(count)
                .padding(.vertical, 2)
            }
            .safeAreaInset(edge: .top) {
                if let visible = account.visible { ProfilePanel(snapshot: visible) }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    SettingsLink { Label("Settings", systemImage: "gearshape") }
                        .buttonStyle(.borderless)
                    Spacer()
                    ThemeButton()
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .navigationSplitViewColumnWidth(200)
        } detail: {
            VStack(spacing: 0) {
                if let visible = account.visible { overview(RepolarkCore.Menu(visible), visible) }
                if !account.changes.isEmpty {
                    SinceCard(changes: account.changes) { change in
                        dashboard.filter = .all
                        dashboard.search = ""
                        dashboard.selection = change.repo
                    }
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
                HStack(spacing: 0) {
                    list(entries, filter, selected: selected?.id).frame(width: 340)
                    Divider()
                    Group {
                        if !account.isSignedIn && account.snapshot == nil {
                            SignInView(account: account).frame(maxWidth: 340)
                        } else if let selected, let pr = account.snapshot?.pullRequest(at: selected.url) {
                            detail(selected, pr)
                        } else if let selected {
                            detail(selected)
                        } else {
                            Color.clear
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Color.rlBackground)
            .navigationTitle(title(filter))
            .toolbar {
                Button { Task { await account.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").disabled(!account.isSignedIn || account.isBusy)
                    .help("Refresh")
            }
            .searchable(text: $dashboard.search, prompt: "Search")
        }
        .tint(.rlAccent)
        .frame(minWidth: 940, minHeight: 560)
    }

    private var isAllClear: Bool { account.visible.map { RepolarkCore.Menu($0).isAllClear } ?? false }

    private func overview(_ menu: RepolarkCore.Menu, _ snapshot: Snapshot) -> some View {
        let updated = account.updated.map { " · updated \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        let health = snapshot.health
        let healthy = health.first { $0.health == .healthy }?.count ?? 0
        // The Inbox also lists these, so say so: otherwise its number looks wrong.
        let rest = menu.inbox.count - menu.needsYou.count
        let more = rest > 0 ? "\(rest) more in the Inbox · " : ""
        // Old or partial data must not claim all is well.
        let isClear = menu.isAllClear && account.problem == nil
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    if menu.badge > 0 {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(menu.badge)").font(.system(size: 30, weight: .bold, design: .rounded))
                                .monospacedDigit().foregroundStyle(Color.rlAccent)
                            Text(menu.badge == 1 ? "needs you" : "need you").font(.title3).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(isClear ? "All clear" : "Nothing urgent")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(isClear ? Color.rlGood : Color.primary)
                    }
                    Text("\(more)\(healthy) of \(snapshot.repos.count) healthy\(updated)").font(.callout).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Spacer()
            }
            if !health.isEmpty { HealthBar(parts: health) }
        }
        .padding(18)
        .card()
        .padding([.horizontal, .top], 16)
        .padding(.bottom, 8)
    }

    // MARK: Middle column

    private func entries(_ filter: RepoFilter) -> [Entry] {
        guard let snapshot = account.snapshot else { return [] }
        if filter == .inbox {
            guard let visible = account.visible else { return [] }
            return RepolarkCore.Menu(visible).inbox
                .filter { dashboard.search.isEmpty || $0.title.localizedCaseInsensitiveContains(dashboard.search) }
                .map { row in
                    let look = row.kind.look
                    return Entry(id: row.id, repo: row.repo, url: row.url, title: row.title, note: row.note,
                                 symbol: look.symbol, color: look.color, label: look.label)
                }
        }
        var repos = snapshot.repos(filter, muted: account.muted, matching: dashboard.search)
        // Newest release first.
        if filter == .releases {
            repos.sort { ($0.latestRelease?.date ?? .distantPast) > ($1.latestRelease?.date ?? .distantPast) }
        }
        return repos.map { repo in
            let state = look(repo.state)
            let muted = account.muted.contains(repo.id) ? " · muted" : ""
            var note = state.label
            if filter == .releases, let latest = repo.latestRelease {
                note = latest.tag + (latest.date.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")
                if let week = account.downloadLog[repo.id]?.gained(days: 7), week.total > 0 { note += " · +\(week.total)" }
            }
            return Entry(id: repo.id, repo: repo.id, url: repo.url, title: repo.name, note: note + muted,
                         symbol: state.symbol, color: state.color, label: state.label)
        }
    }

    private func count(_ filter: RepoFilter) -> Int {
        if filter == .inbox { return account.visible.map { RepolarkCore.Menu($0).inbox.count } ?? 0 }
        return account.snapshot?.repos(filter, muted: account.muted).count ?? 0
    }

    @ViewBuilder private func list(_ entries: [Entry], _ filter: RepoFilter, selected: String?) -> some View {
        VStack(spacing: 0) {
            if let problem = account.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.rlWarning).padding(8)
            }
            if filter == .releases, let week = weekOfDownloads {
                Text(week).font(.callout.weight(.semibold)).foregroundStyle(Color.rlGood).padding(8)
            }
            if account.snapshot == nil {
                message(account.isSignedIn ? "Reading GitHub…" : "Sign in to see your repositories.")
            } else if entries.isEmpty {
                message(filter == .inbox && dashboard.search.isEmpty && account.problem == nil && isAllClear ? "Nothing needs you" : "Nothing here")
            } else {
                List(entries, selection: Binding(get: { selected }, set: { dashboard.selection = $0 })) { entry in
                    HStack(spacing: 10) {
                        IconTile(symbol: entry.symbol, color: entry.color)
                            .accessibilityLabel(entry.label)
                        VStack(alignment: .leading) {
                            Text(entry.title).fontWeight(.semibold)
                            Text(entry.note).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .padding(.vertical, 5)
                    .accessibilityElement(children: .combine)
                    .listRowSeparator(.hidden)
                }
                .scrollContentBackground(.hidden)
                // The primary action is Return or a double click.
                .contextMenu(forSelectionType: String.self) { ids in
                    if let entry = entries.first(where: { ids.contains($0.id) }) {
                        Button("Open on GitHub") { openURL(entry.url) }
                        muteButton(entry.repo)
                    }
                } primaryAction: { ids in
                    if let entry = entries.first(where: { ids.contains($0.id) }) { openURL(entry.url) }
                }
            }
        }
    }

    /// All repositories together.
    private var weekOfDownloads: String? {
        let gains = (account.visible?.repos ?? []).compactMap { account.downloadLog[$0.id]?.gained(days: 7) }
        guard let since = gains.map(\.since).min() else { return nil }
        return "+\(gains.reduce(0) { $0 + $1.total }) downloads since \(day(since))"
    }

    private func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(date) { return "yesterday" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    private func message(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Details

    private func detail(_ entry: Entry) -> some View {
        let repo = account.snapshot?.repos.first { $0.id == entry.repo }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(entry, title: repo?.name ?? entry.title,
                       subtitle: repo.map(status) ?? "\(entry.repo) · \(entry.note)")
                if let repo {
                    // What is wrong comes first; what is fine stays small.
                    if dashboard.filter == .releases { releases(repo) }
                    if !repo.failedChecks.isEmpty { failures(repo) }
                    if repo.alerts.count > 0 { alerts(repo) }
                    if !repo.pullRequests.isEmpty {
                        section("Pull requests", "arrow.triangle.pull", .blue) {
                            ForEach(repo.pullRequests, id: \.url) { pr in
                                Link("#\(String(pr.number)) \(pr.title)\(pr.trouble.map { " · \($0)" } ?? "")", destination: pr.url)
                            }
                        }
                    }
                    if dashboard.filter != .releases && repo.latestRelease != nil { releases(repo) }
                    if repo.checkRuns.count > repo.failedChecks.count { otherChecks(repo) }
                    VStack(alignment: .leading, spacing: 4) {
                        if repo.alerts == .unavailable { Text("Security alerts unavailable") }
                        if repo.alerts == .zero { Text("No security alerts") }
                        if repo.pullRequests.isEmpty { Text("No open pull requests") }
                        if repo.latestRelease == nil { Text("No releases") }
                        if repo.checkRuns.isEmpty { Text("No checks reported on \(repo.defaultBranch)") }
                        if let commit = repo.lastCommit {
                            let date = repo.lastCommitDate.map { " · \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
                            Text(verbatim: "Last commit: \(commit)\(date)")
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: repo?.failedChecks.compactMap(\.id)) {
            if let repo { await account.explain(repo) }
        }
        .task(id: repo?.id) {
            if let repo { await account.loadReleases(repo) }
        }
    }

    private func detail(_ entry: Entry, _ pr: PullRequest) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header(entry, title: pr.title.isEmpty ? pr.label : pr.title,
                       subtitle: "\(pr.repo) #\(String(pr.number))\(pr.author.isEmpty ? "" : " by \(pr.author)")")
                section("Status", "info.circle", .secondary) {
                    let state = look(Check(name: "", state: pr.checks))
                    Label {
                        Text("Checks: \(state.label.lowercased())")
                    } icon: {
                        Image(systemName: state.symbol).foregroundStyle(state.color)
                    }
                    if pr.hasConflicts { Text("Has merge conflicts") }
                    if pr.changesRequested { Text("Changes requested") }
                    Text(entry.note).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func header(_ entry: Entry, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: entry.symbol, color: entry.color, size: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title2.bold()).textSelection(.enabled)
                Text(subtitle).foregroundStyle(.secondary)
                HStack {
                    Button("Open on GitHub") { openURL(entry.url) }.buttonStyle(AccentButtonStyle())
                    muteButton(entry.repo)
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [entry.color.opacity(0.18), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
        .card()
    }

    private func failures(_ repo: Repo) -> some View {
        section("Why it is failing", "xmark.octagon.fill", .red) {
            ForEach(Array(repo.failedChecks.enumerated()), id: \.offset) { offset, check in
                if offset > 0 { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(verbatim: check.name).fontWeight(.semibold)
                        Spacer()
                        if let url = check.url { Link("View log", destination: url) }
                        ignoreButton(repo, check)
                    }
                    if let reason = check.id.flatMap({ account.reasons[$0] }) {
                        if let step = reason.step {
                            Text(verbatim: "Failed at step: \(step)").foregroundStyle(.secondary)
                        }
                        ForEach(Array(reason.messages.enumerated()), id: \.offset) { _, message in
                            Text(verbatim: message)
                                .font(.callout.monospaced()).lineLimit(6).textSelection(.enabled)
                                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
        }
    }

    private func releases(_ repo: Repo) -> some View {
        let history = account.releases[repo.id]
        let log = account.downloadLog[repo.id] ?? []
        let today = log.gained(days: 1)
        let week = log.gained(days: 7)
        return section("Releases", "tag.fill", .teal) {
            if let history {
                Text(history.total > history.recent.count
                     ? "\(history.downloads) downloads in the newest \(history.recent.count) of \(history.total) releases"
                     : "\(history.downloads) downloads in \(history.total) \(history.total == 1 ? "release" : "releases")")
                    .foregroundStyle(.secondary)
                if let today, let week {
                    // Two numbers only once we have watched for longer than a day.
                    let longer = week.since < today.since ? " · +\(week.total) since \(day(week.since))" : ""
                    Label("+\(today.total) since \(day(today.since))\(longer)", systemImage: "chart.line.uptrend.xyaxis")
                        .fontWeight(.semibold).foregroundStyle(today.total + week.total > 0 ? Color.rlGood : Color.secondary)
                } else {
                    Text("New downloads will show up here.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(Array(history.recent.enumerated()), id: \.element.url) { _, release in
                    Divider()
                    releaseRow(release, isLatest: release.url == repo.latestRelease?.url, new: week?.byTag[release.tag] ?? 0)
                }
            } else if let latest = repo.latestRelease {
                // Shown until the history arrives, or if it cannot be read.
                Link("Latest: \(latest.tag)", destination: latest.url)
            }
            Link("Open releases on GitHub", destination: repo.url.appending(path: "releases"))
        }
    }

    private func releaseRow(_ release: Release, isLatest: Bool, new: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Link(release.tag, destination: release.url).fontWeight(.semibold)
                if isLatest || release.isPrerelease {
                    let color = isLatest ? Color.rlGood : Color.rlWarning
                    Text(isLatest ? "Latest" : "Pre-release").font(.caption.weight(.semibold)).foregroundStyle(color)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(color.opacity(0.16), in: Capsule())
                }
                if let date = release.date {
                    Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if new > 0 {
                    Text("+\(new)").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Color.rlGood)
                        .accessibilityLabel("\(new) new this week")
                }
                Label("\(release.downloads)", systemImage: "arrow.down.circle")
                    .monospacedDigit().accessibilityLabel("\(release.downloads) downloads")
            }
            ForEach(release.files, id: \.name) { file in
                HStack {
                    Text(verbatim: file.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(file.downloads)").monospacedDigit()
                }
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func alerts(_ repo: Repo) -> some View {
        let packages = repo.riskyPackages
        return section("Security: \(repo.alerts.summary)", "shield.lefthalf.filled", repo.alerts.isSerious ? .red : .rlWarning) {
            ForEach(Array(packages.prefix(5).enumerated()), id: \.element.name) { offset, package in
                if offset > 0 { Divider() }
                HStack(alignment: .top, spacing: 10) {
                    severityTag(package.worst)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: package.count > 1 ? "\(package.name) · \(package.count) alerts" : package.name)
                            .fontWeight(.semibold)
                        Text(verbatim: package.summary).foregroundStyle(.secondary)
                        Text(verbatim: package.fixedIn.map { "Fix: update to \($0)" } ?? "No fixed version for every alert")
                            .font(.caption).foregroundStyle(package.fixedIn == nil ? Color.secondary : Color.rlGood)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Link(packages.count > 5 ? "See all \(packages.count) packages on GitHub" : "Open alerts on GitHub",
                 destination: repo.url.appending(path: "security/dependabot"))
        }
    }

    private func severityTag(_ severity: Severity?) -> some View {
        let look: (String, Color) = switch severity {
        case .critical: ("Critical", .red)
        case .high: ("High", .orange)
        case .moderate: ("Moderate", .rlWarning)
        case .low: ("Low", .gray)
        case nil: ("Unknown", .gray)
        }
        return Text(look.0).font(.caption.weight(.semibold)).foregroundStyle(look.1)
            .frame(width: 70).padding(.vertical, 3)
            .background(look.1.opacity(0.16), in: Capsule())
    }

    /// Everything that is not a failure: passing, running and ignored checks.
    private func otherChecks(_ repo: Repo) -> some View {
        // Ignored first, so Stop Ignoring is easy to find.
        let others = repo.checkRuns.filter { $0.state != .failing || $0.isIgnored }
            .sorted { $0.isIgnored && !$1.isIgnored }
        return DisclosureGroup(others.count == 1 ? "1 other check" : "\(others.count) other checks") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(others.enumerated()), id: \.offset) { _, check in
                    HStack {
                        let state = look(check)
                        Image(systemName: state.symbol).foregroundStyle(state.color).frame(width: 18)
                            .accessibilityLabel(state.label)
                        if let url = check.url { Link(check.name, destination: url) } else { Text(check.name) }
                        Spacer()
                        ignoreButton(repo, check)
                    }
                }
                if !repo.hasAllChecks {
                    Text("Not every check is listed, so ignoring cannot turn this one green.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)
        }
        .padding(14)
        .card()
    }

    @ViewBuilder private func ignoreButton(_ repo: Repo, _ check: Check) -> some View {
        if check.isIgnored {
            Button("Stop Ignoring") { account.setIgnored(repo.id, check.name, false) }
                .controlSize(.small).accessibilityLabel("Stop ignoring \(check.name)")
        } else if check.state == .failing {
            Button("Ignore") { account.setIgnored(repo.id, check.name, true) }
                .controlSize(.small).accessibilityLabel("Ignore \(check.name)")
                .help("This check will no longer turn \(repo.name) red")
        }
    }

    private func section(_ title: String, _ symbol: String, _ color: Color, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).foregroundStyle(color)
            }
            .font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func muteButton(_ repo: String) -> some View {
        let isMuted = account.muted.contains(repo)
        return Button(isMuted ? "Unmute" : "Mute") { account.setMuted(repo, !isMuted) }
            .accessibilityLabel("\(isMuted ? "Unmute" : "Mute") \(repo)")
    }

    private func status(_ repo: Repo) -> String {
        switch repo.checks {
        case .passing: "\(repo.defaultBranch) is passing"
        case .failing:
            "\(repo.defaultBranch) is failing" + (repo.failingSince.map { " since \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
        case .running: "\(repo.defaultBranch) is running"
        case .none: "No checks count on \(repo.defaultBranch)"
        }
    }

    private func look(_ check: Check) -> (symbol: String, color: Color, label: String) {
        if check.isIgnored { return ("eye.slash", .secondary, "Ignored") }
        return switch check.state {
        case .failing: ("xmark.octagon.fill", .red, "Failing")
        case .passing: ("checkmark.circle.fill", .rlGood, "Passing")
        case .running: ("clock.fill", .purple, "Running")
        case .none: ("minus.circle", .secondary, "No result")
        }
    }

    private func title(_ filter: RepoFilter) -> String {
        switch filter {
        case .inbox: "Inbox"
        case .broken: "Broken"
        case .dependencyUpdates: "Updates"
        case .withPullRequests: "Pull Requests"
        case .releases: "Releases"
        case .healthy: "Healthy"
        case .all: "All Repositories"
        case .muted: "Muted"
        }
    }

    private func color(_ filter: RepoFilter) -> Color {
        switch filter {
        case .inbox: .rlAccent
        case .broken: .red
        case .dependencyUpdates: .purple
        case .withPullRequests: .blue
        case .releases: .indigo
        case .healthy: .rlGood
        case .all: .teal
        case .muted: .gray
        }
    }

    private func symbol(_ filter: RepoFilter) -> String {
        switch filter {
        case .inbox: "tray"
        case .broken: "xmark.octagon"
        case .dependencyUpdates: "shippingbox"
        case .withPullRequests: "arrow.triangle.pull"
        case .releases: "tag"
        case .healthy: "checkmark.circle"
        case .all: "square.stack"
        case .muted: "bell.slash"
        }
    }

    private func look(_ state: RepoState) -> (symbol: String, color: Color, label: String) {
        switch state {
        case .broken: ("xmark.octagon.fill", .red, "Broken")
        case .check: ("exclamationmark.triangle.fill", .rlWarning, "Worth a look")
        case .pullRequestsOpen: ("arrow.triangle.pull", .blue, "Pull requests open")
        case .running: ("clock.fill", .purple, "Running")
        case .incomplete: ("questionmark.circle", .rlWarning, "Could not read everything")
        case .healthy: ("checkmark.circle.fill", .rlGood, "Healthy")
        case .alertsUnknown: ("questionmark.circle", .secondary, "Passing, alerts unknown")
        case .noChecks: ("minus.circle", .secondary, "No checks")
        }
    }
}
