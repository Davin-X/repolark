import Observation
import RepolarkCore
import RepolarkGitHub
import SwiftUI

/// What you picked in the dashboard. Kept by the app, so it survives closing the window.
@MainActor @Observable final class Dashboard {
    var filter: RepoFilter? = .inbox
    var selection: String?
    var criteria = Criteria()
    var search = ""
    /// Repositories whose pull requests are all shown, not only the first few.
    var expanded: Set<String> = []
    /// Goes up each time ⌘F asks for the search box.
    var searchRequests = 0

    /// Goes to one item. A search left over from before must not hide it.
    func show(_ item: String?, in filter: RepoFilter) {
        self.filter = filter
        criteria = Criteria()
        search = ""
        selection = item
    }

    /// The repository's inbox item, or else the repository in a list that has it.
    func show(_ change: Change, in visible: Snapshot?) {
        if let row = visible.flatMap({ RepolarkCore.Menu($0).inbox.first { $0.repo == change.repo } }) {
            show(row.id, in: .inbox)
        } else {
            show(change.repo, in: change.kind == .release || change.kind == .downloads ? .releases : .all)
        }
    }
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
    /// Set for inbox items, which can be snoozed.
    var row: Row?
}

struct DashboardView: View {
    let account: Account
    let dashboard: Dashboard
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var dashboard = dashboard
        let filter = dashboard.filter ?? .inbox
        let menu = account.visible.map { RepolarkCore.Menu($0) }
        let entries = matching(entries(filter, menu: menu), in: filter)
        // The first item is open until you pick one, so the details are never blank.
        let selected = entries.first { $0.id == dashboard.selection } ?? entries.first
        NavigationSplitView {
            List(RepoFilter.allCases, id: \.self, selection: $dashboard.filter) { filter in
                let count = count(filter, menu: menu)
                Label {
                    HStack(spacing: 4) {
                        Text(Self.title(filter)).font(.rlBody.weight(.medium))
                        Spacer(minLength: 0)
                        if count > 0 {
                            Text(count.formatted()).font(.rlMeta.weight(.semibold)).monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.primary.opacity(0.08), in: Capsule())
                        }
                    }
                } icon: {
                    // Colour only where it means a state.
                    Image(systemName: symbol(filter))
                        .foregroundStyle(dashboard.filter == filter ? Color.primary :
                                         count > 0 && filter == .broken ? Color.rlDanger
                                         : count > 0 && filter == .healthy ? Color.rlGood : Color.rlMuted)
                }
                .padding(.vertical, 4)
            }
            .safeAreaInset(edge: .top) {
                if let visible = account.visible {
                    VStack(spacing: 4) {
                        if account.isDemo { Label("Demo data", systemImage: "testtube.2").font(.headline) }
                        ProfilePanel(snapshot: visible)
                        let critical = account.snapshot?.repos.filter {
                            account.muted.contains($0.id) && $0.alerts.worst == .critical
                        } ?? []
                        if !critical.isEmpty {
                            Menu("Muted critical · \(critical.count) \(critical.count == 1 ? "repo" : "repos")") {
                                ForEach(critical, id: \.id) { repo in
                                    Button(repo.id) { dashboard.show(repo.id, in: .muted) }
                                }
                            }.menuStyle(.borderlessButton).tint(Color.rlDanger).padding(.horizontal, 8)
                        }
                    }.padding(.bottom, 6)
                }
            }
            .safeAreaInset(edge: .bottom) {
                // Settings and the theme live in the app menu (⌘,), as in other Mac apps.
                if let updated = account.updated {
                    Text("Refreshed \(updated.formatted(date: .omitted, time: .shortened))")
                        .font(.rlMeta).foregroundStyle(Color.rlMuted).lineLimit(1).minimumScaleFactor(0.9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
            // On the sidebar, so it sits beside the collapse button.
            .toolbar { ToolbarItem { RefreshButton(account: account) } }
            // Room for the three profile stats side by side.
            .navigationSplitViewColumnWidth(min: 220, ideal: 236, max: 280)
        } content: {
            list(entries, filter, selected: selected?.id, menu: menu)
            // Keep the work list distinct from the detail canvas.
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.rlSurface)
            .navigationTitle(Self.title(filter))
            // The stock title stretches over the empty bar and eats the double-click that zooms
            // the window; a dropdown also switches tabs while the sidebar is hidden.
            .hidingToolbarTitle()
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Menu {
                        ForEach(RepoFilter.allCases, id: \.self) { tab in
                            Button(Self.title(tab)) { dashboard.filter = tab }
                        }
                    } label: {
                        Text(Self.title(filter)).font(.rlHeading)
                    }
                    .menuStyle(.borderlessButton)
                    .tint(.primary)
                    .fixedSize()
                }
            }
            .navigationSplitViewColumnWidth(min: 280, ideal: 380, max: 460)
        } detail: {
            Group {
                if !account.isSignedIn && account.snapshot == nil {
                    SignInView(account: account).frame(maxWidth: 340)
                } else if let selected, let pr = account.snapshot?.pullRequest(at: selected.url) {
                    detail(selected, pr)
                } else if let selected, let issue = account.snapshot?.issue(at: selected.url) {
                    detail(selected, issue)
                } else if let selected {
                    detail(selected)
                } else {
                    ContentUnavailableView("No Selection", systemImage: symbol(filter))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.rlBackground)
            // Narrower than this and short values break into one letter a line.
            .navigationSplitViewColumnWidth(min: 300, ideal: 460)
            // At the window's right edge, as in Mail; the bar between stays free for double-click.
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Spacer() }
                ToolbarItem(placement: .primaryAction) {
                    SearchField(text: $dashboard.search, requests: dashboard.searchRequests,
                                prompt: filter == .inbox ? "Search inbox"
                                    : filter == .reviews || filter == .withPullRequests || filter == .dependencyUpdates ? "Search PRs" : "Search repositories")
                        .frame(width: 208)
                }
            }
        }
        .font(.rlBody)
        .tint(.rlAccent)
        // Sidebar 220 + list 280 + details 300; any narrower clips both edges.
        .frame(minWidth: 800, minHeight: 560)
        .onChange(of: account.snapshot?.account) { previous, current in
            if previous != nil && previous != current {
                dashboard.show(nil, in: .inbox)
                dashboard.expanded.removeAll()
            }
        }
    }

    private var sinceCard: some View {
        SinceCard(changes: account.changes, markSeen: account.markSeen) { dashboard.show($0, in: account.visible) }
    }

    // MARK: Middle column

    private func matching(_ entries: [Entry], in filter: RepoFilter) -> [Entry] {
        let criteria = dashboard.criteria
        guard criteria != Criteria(), let snapshot = account.snapshot else { return entries }
        let repos = Dictionary(snapshot.repos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let needsDates = criteria.days > 0
        let includesPulls = filter == .inbox || filter == .reviews || filter == .withPullRequests || filter == .dependencyUpdates
        let dates = needsDates && includesPulls ? snapshot.itemDates : [:]
        return entries.filter { entry in
            let repo = repos[entry.repo]
            let date: Date?
            if !needsDates { date = nil }
            else if filter == .releases { date = repo?.latestRelease?.date }
            else if let itemDate = dates[entry.url] {
                date = itemDate
            } else {
                let oldest = repo?.advisories.filter { criteria.severity == nil || $0.severity == criteria.severity }
                    .compactMap(\.created).min()
                let failure = repo?.checks == .failing ? repo?.failingSince : nil
                date = criteria.severity != nil ? oldest : failure ?? oldest ?? repo?.lastCommitDate
            }
            return criteria.matches(entry.repo, severity: repo?.alerts.worst, date: date)
        }
    }

    private func entries(_ filter: RepoFilter, menu: RepolarkCore.Menu?) -> [Entry] {
        guard let snapshot = account.snapshot else { return [] }
        if filter == .reviews {
            return (account.visible?.inbox?.reviewRequests ?? []).filter {
                dashboard.search.isEmpty || "\($0.repo) \($0.title) \($0.author)".localizedCaseInsensitiveContains(dashboard.search)
            }.map { pr in
                let blockers = [pr.isDraft ? "draft" : nil, pr.hasConflicts ? "conflicts" : nil,
                                pr.changesRequested ? "changes requested" : nil,
                                pr.checks == .failing ? "failing checks" : nil].compactMap { $0 }
                let note = blockers.isEmpty ? "review requested" : blockers.joined(separator: ", ")
                return Entry(id: pr.url.absoluteString, repo: pr.repo, url: pr.url, title: name(pr),
                             note: "\(pr.repo) · \(note)", symbol: "person.crop.circle", color: blockers.isEmpty ? .rlAccent : .rlWarning,
                             label: note)
            }
        }
        if filter == .inbox {
            return (menu?.inbox ?? [])
                .filter { dashboard.search.isEmpty || $0.title.localizedCaseInsensitiveContains(dashboard.search) }
                .map { row in
                    let look = row.look
                    return Entry(id: row.id, repo: row.repo, url: row.url, title: row.title, note: row.note,
                                 symbol: look.symbol, color: look.color, label: look.label, row: row)
                }
        }
        if filter == .withPullRequests || filter == .dependencyUpdates {
            return pullRequestRepos(filter).flatMap(\.pullRequests).map { pr in
                let state = look(Check(name: "", state: pr.checks))
                let note = [pr.author.isEmpty ? nil : "by \(pr.author)",
                            pr.isDraft ? "draft" : nil, pr.trouble].compactMap { $0 }.joined(separator: " · ")
                return Entry(id: pr.url.absoluteString, repo: pr.repo, url: pr.url, title: name(pr), note: note,
                             symbol: state.symbol, color: state.color, label: "Checks: \(state.label)")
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
            let isSecurity = repo.checks != .failing && repo.alerts.count > 0
                && filter != .releases
            if isSecurity { note = repo.alertSummary }
            if filter == .releases, let latest = repo.latestRelease {
                note = latest.tag + (latest.date.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")
                if let anomaly = account.downloadLog[repo.id]?.downloadAnomaly() { note = "⚠ " + anomaly + " · " + note }
                if let week = account.downloadLog[repo.id]?.gained(days: 7), week.total > 0 { note += " · +\(week.total) this week" }
            }
            return Entry(id: repo.id, repo: repo.id, url: repo.url, title: repo.name, note: note + muted,
                         symbol: isSecurity ? "exclamationmark.shield.fill" : state.symbol, color: state.color, label: state.label)
        }
    }

    private func pullRequestRepos(_ filter: RepoFilter) -> [Repo] {
        account.snapshot?.pullRequestRepos(filter, muted: account.muted, matching: dashboard.search) ?? []
    }

    private func count(_ filter: RepoFilter, menu: RepolarkCore.Menu?) -> Int {
        if filter == .withPullRequests || filter == .dependencyUpdates {
            // Like the other counts, whatever you search for.
            return (account.snapshot?.pullRequestRepos(filter, muted: account.muted) ?? []).reduce(0) { $0 + $1.pullRequests.count + $1.unlistedPullRequests }
        }
        if filter == .reviews { return account.visible?.inbox?.reviewRequests.count ?? 0 }
        if filter == .inbox { return menu.map { $0.inbox.count + $0.unlistedIssues } ?? 0 }
        return account.snapshot?.repos(filter, muted: account.muted).count ?? 0
    }

    @ViewBuilder private func list(_ entries: [Entry], _ filter: RepoFilter, selected: String?, menu: RepolarkCore.Menu?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let problem = account.problem {
                let age = (account.updated ?? account.syncDates["Repositories"]).map { " · last successful sync \($0.formatted())" } ?? ""
                Label(problem + age, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Color.rlWarning).padding(8)
            }
            SourceStatus(account: account)
            if let snapshot = account.snapshot {
                FilterBar(account: account, login: snapshot.account, dashboard: dashboard, rows: entries.compactMap(\.row),
                          matches: entries.count).id(snapshot.account)
            }
            if filter == .reviews, let inbox = account.visible?.inbox, inbox.reviewRequestCount > inbox.reviewRequests.count {
                Link("More requests on GitHub ↗", destination: URL(string: "https://github.com/pulls/review-requested")!).padding(8).buttonStyle(DashboardLinkStyle())
            }
            if filter == .releases, let week = weekOfDownloads {
                Text(week).font(.callout.weight(.semibold)).foregroundStyle(Color.rlMuted).padding(8)
            }
            let shared = filter == .dependencyUpdates && dashboard.criteria == Criteria() ? sharedPackages : []
            if account.snapshot == nil {
                message(account.isSignedIn ? "Reading GitHub…" : "Sign in to see your repositories.")
            } else if entries.isEmpty {
                if filter == .inbox && !account.changes.isEmpty { sinceCard.padding(12) }
                if !shared.isEmpty { ScrollView { sharedCard(shared).padding(12) } }
                ContentUnavailableView(emptyMessage(filter, isAllClear: menu?.isAllClear ?? false), systemImage: symbol(filter))
            } else {
                List(selection: Binding(get: { selected }, set: { dashboard.selection = $0 })) {
                    if filter == .inbox && !account.changes.isEmpty {
                        sinceCard.padding(.bottom, 6).listRowSeparator(.hidden).selectionDisabled()
                    }
                    if !shared.isEmpty {
                        sharedCard(shared).padding(.bottom, 6).listRowSeparator(.hidden).selectionDisabled()
                    }
                    if filter == .withPullRequests || filter == .dependencyUpdates {
                        let rows = Dictionary(grouping: entries, by: \.repo)
                        ForEach(pullRequestRepos(filter).filter { rows[$0.id] != nil || dashboard.criteria == Criteria() }, id: \.id) { repo in
                            pullRequestSection(repo, rows[repo.id] ?? [], selected: selected)
                        }
                    } else {
                        ForEach(entries) { line($0, selected: selected) }
                    }
                }
                // The primary action is Return or a double click.
                .contextMenu(forSelectionType: String.self) { ids in
                    if let entry = entries.first(where: { ids.contains($0.id) }) {
                        Button("Open on GitHub") { openURL(entry.url) }
                        if let row = entry.row { SnoozeMenu(account: account, row: row) }
                        if entry.row?.group == nil { muteButton(entry.repo) }
                    }
                } primaryAction: { ids in
                    if let entry = entries.first(where: { ids.contains($0.id) }) { openURL(entry.url) }
                }
            }
            let unlistedIssues = menu?.unlistedIssues ?? 0
            if filter == .inbox && unlistedIssues > 0 {
                Link("\(unlistedIssues) more unanswered \(unlistedIssues == 1 ? "issue" : "issues") on GitHub ↗",
                     destination: URL(string: "https://github.com/issues?q=is%3Aissue+is%3Aopen+archived%3Afalse+user%3A%40me+-author%3A%40me+comments%3A0+sort%3Acreated-desc")!).buttonStyle(DashboardLinkStyle())
                    .font(.callout).padding(8)
            }
            let snoozed = menu?.snoozedCount ?? 0
            if filter == .inbox && snoozed > 0 {
                Button("\(snoozed) snoozed · Show again") { account.wakeSnoozed() }
                    .buttonStyle(DashboardLinkStyle()).font(.callout).padding(8)
            }
        }
    }

    private func pullRequestSection(_ repo: Repo, _ pulls: [Entry], selected: String?) -> some View {
        let limit = 5
        // The open one must not vanish when newer activity pushes it down.
        let isOpenBelow = pulls.dropFirst(limit).contains { $0.id == selected }
        let isCut = pulls.count > limit && dashboard.search.isEmpty && !dashboard.expanded.contains(repo.id) && !isOpenBelow
        let total = pulls.count + repo.unlistedPullRequests
        // Plain rows: a section header sticks to the top on a dark band, so the first name would look unlike the rest.
        return Group {
            HStack {
                Text(verbatim: repo.name).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(total)").foregroundStyle(Color.rlMuted)
                    .accessibilityLabel("\(total) pull \(total == 1 ? "request" : "requests")")
            }
            .padding(.top, 10).padding(.horizontal, 6).listRowSeparator(.hidden).selectionDisabled()
            // Stays open when you then pick one higher up.
            .onChange(of: isOpenBelow, initial: true) { _, isBelow in
                if isBelow { dashboard.expanded.insert(repo.id) }
            }
            ForEach(isCut ? Array(pulls.prefix(limit)) : pulls) { line($0, selected: selected) }
            if isCut {
                Button("Show \(pulls.count - limit) more") { dashboard.expanded.insert(repo.id) }
                    .buttonStyle(DashboardLinkStyle()).font(.callout).padding(.leading, 6).listRowSeparator(.hidden).selectionDisabled()
            } else if repo.unlistedPullRequests > 0 {
                Link("\(repo.unlistedPullRequests) more on GitHub ↗", destination: repo.url.appending(path: "pulls")).buttonStyle(DashboardLinkStyle())
                    .font(.callout).padding(.leading, 6).listRowSeparator(.hidden).selectionDisabled()
            }
        }
    }

    private func line(_ entry: Entry, selected: String?) -> some View {
        HStack(spacing: 10) {
            IconTile(symbol: entry.symbol, color: entry.color)
                .background(entry.id == selected ? Color.rlSurface : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityLabel(entry.label)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                Text(entry.note).font(.rlMeta).foregroundStyle(.primary).lineLimit(2)
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 9)
        // Stays visible when the grey system highlight fades with focus elsewhere.
        .overlay(alignment: .leading) {
            if entry.id == selected { Capsule().fill(.primary.opacity(0.8)).frame(width: 3).padding(.vertical, 6) }
        }
        .accessibilityElement(children: .combine)
        .listRowSeparator(.hidden)
    }

    private var sharedPackages: [SharedPackage] {
        let search = dashboard.search
        return (account.visible?.sharedPackages ?? []).filter { shared in
            search.isEmpty || ([shared.package.name] + shared.repos).contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    private func sharedCard(_ shared: [SharedPackage]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Vulnerable in several repositories").font(.headline).accessibilityAddTraits(.isHeader)
            // shortcut: shows the five that reach the most repositories, add a full list if people have more.
            ForEach(Array(shared.prefix(5).enumerated()), id: \.offset) { _, item in
                Divider()
                HStack(alignment: .top, spacing: 10) {
                    severityTag(item.package.worst)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: "\(item.package.name) · \(item.repos.count) repositories").fontWeight(.semibold)
                        fixLine(item.package)
                        ForEach(item.repos, id: \.self) { id in
                            if let repo = account.snapshot?.repos.first(where: { $0.id == id }) {
                                Link(repo.name, destination: repo.url.appending(path: "security/dependabot")).buttonStyle(DashboardLinkStyle())
                                    .font(.callout)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .card()
    }

    /// The checkmark says at a glance which ones you can fix now.
    private func fixLine(_ package: RiskyPackage) -> some View {
        Label {
            Text(verbatim: package.fixNote).foregroundStyle(package.fixedIn == nil ? Color.rlMuted : Color.primary)
        } icon: {
            Image(systemName: package.fixedIn == nil ? "minus.circle" : "checkmark.circle.fill")
                .foregroundStyle(package.fixedIn == nil ? Color.rlMuted : Color.rlGood)
                .accessibilityHidden(true)
        }
        .font(.callout)
    }

    private func emptyMessage(_ filter: RepoFilter, isAllClear: Bool) -> String {
        if !dashboard.search.isEmpty || dashboard.criteria != Criteria() { return "No matches" }
        return switch filter {
        // Old or partial data must not claim all is well.
        case .reviews: account.visible?.inbox == nil ? "Review requests unavailable" : "No reviews requested"
        case .inbox: account.problem == nil && isAllClear ? "Nothing needs you" : "Nothing here"
        case .broken: "No broken repositories"
        case .dependencyUpdates: "No dependency updates waiting"
        case .withPullRequests: "No open pull requests"
        case .releases: "No releases"
        case .healthy: "No healthy repositories"
        case .all: "No repositories"
        case .muted: "Nothing muted"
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
        Text(text).foregroundStyle(Color.rlMuted).multilineTextAlignment(.center).padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Details

    private func detail(_ entry: Entry) -> some View {
        let repo = account.snapshot?.repos.first { $0.id == entry.repo }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(entry, title: repo?.name ?? entry.title,
                       subtitle: repo.map(subtitle) ?? "\(entry.repo) · \(entry.note)",
                       stars: repo?.stars, forks: repo?.forks,
                       action: repo.flatMap(mainAction))
                if let repo {
                    // What is wrong comes first; what is fine stays small.
                    if dashboard.filter == .releases { releases(repo) }
                    if !repo.failedChecks.isEmpty { failures(repo) }
                    if repo.alerts.count > 0 { alerts(repo) }
                    pullRequests(repo)
                    if dashboard.filter != .releases && repo.latestRelease != nil { releases(repo) }
                    if repo.checkRuns.count > repo.failedChecks.count { otherChecks(repo) }
                    section("Details", "info.circle", .rlAccent) {
                        Text(account.isDemo ? "Sample data" : "Snapshot · \(account.updated?.formatted() ?? "Unavailable")")
                            .foregroundStyle(Color.rlMuted)
                        if repo.checks != .none {
                            LabeledContent("Check coverage", value: "\(repo.checkRuns.count) listed · \(repo.hasAllChecks ? "Complete" : "Partial")")
                        }
                        if repo.alerts.count > 0 {
                            LabeledContent("Alert coverage", value: "\(repo.advisories.count) of \(repo.alerts.count) loaded")
                        }
                        if repo.alerts == .unavailable { LabeledContent("Security alerts", value: "Unavailable") }
                        if repo.alerts == .zero { LabeledContent("Security alerts", value: "None") }
                        LabeledContent("Open pull requests", value: repo.isIncomplete && repo.pullRequests.isEmpty ? "Unavailable" : "\(repo.pullRequests.count) of \(repo.pullRequests.count + repo.unlistedPullRequests) shown")
                        if repo.latestRelease == nil { LabeledContent("Releases", value: repo.isIncomplete ? "Unavailable" : "None published") }
                        if repo.checkRuns.isEmpty && repo.checks == .none { LabeledContent("Checks on \(repo.defaultBranch)", value: repo.isIncomplete ? "Unavailable" : "None reported") }
                        if let commit = repo.lastCommit {
                            let date = repo.lastCommitDate.map { " · \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
                            LabeledContent("Last commit", value: "\(commit)\(date)")
                        }
                    }
                }
            }
            .frame(maxWidth: 1200, alignment: .leading)
            .padding(18)
            .frame(maxWidth: .infinity)
        }
        .task(id: repo?.failedChecks.compactMap(\.id)) {
            if let repo { await account.explain(repo) }
        }
        .task(id: repo?.id) {
            if let repo { await account.loadReleases(repo) }
        }
    }

    private struct PullRefresh: Equatable {
        let url: URL
        let snapshot: Date?
    }

    private func detail(_ entry: Entry, _ pr: PullRequest) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let by = pr.author.isEmpty ? "" : " by \(pr.author)"
                let when = pr.updated.map { " · updated \($0.formatted(.relative(presentation: .named)))" } ?? ""
                let size = account.changeSizes[pr.url]
                if pr.checks == .failing || size?.failedChecks?.isEmpty == false {
                    section("Failing checks", "xmark.octagon.fill", .rlDanger) {
                        let failed = size?.failedChecks ?? []
                        if failed.isEmpty {
                            Text("Check names unavailable. Open Checks to identify the failed job and review its first error.")
                        } else {
                            ForEach(Array(failed.enumerated()), id: \.offset) { _, check in
                                Text(verbatim: check.name).font(.rlHeading)
                                Text("Review the first error, fix it on the PR branch, then rerun the check.")
                                if let url = check.url {
                                    Link("Open \(check.name) log ↗", destination: url).buttonStyle(DashboardLinkStyle())
                                }
                            }
                        }
                        Link("Open PR checks ↗", destination: pr.url.appending(path: "checks")).buttonStyle(DashboardLinkStyle())
                    }
                }
                header(entry, title: pr.title.isEmpty ? pr.label : pr.title,
                       subtitle: "\(pr.repo) #\(String(pr.number))\(by)\(when)")
                section("Status", "info.circle", .rlAccent) {
                    let state = look(Check(name: "", state: pr.checks))
                    Label {
                        Text(pr.checks == .none ? "No check result reported" : "Checks: \(state.label.lowercased())")
                    } icon: {
                        Image(systemName: state.symbol).foregroundStyle(state.color)
                    }
                    if pr.isDraft { Text("Draft: not ready for review") }
                    if pr.isApproved { Text("Approved") }
                    if pr.changesRequested { Text("Changes requested") }
                    if pr.hasConflicts { Text("Has merge conflicts") }
                    if pr.isDependencyUpdate { Text("Dependency update").foregroundStyle(Color.rlMuted) }
                    if pr.checks != .failing {
                        Link("View checks ↗", destination: pr.url.appending(path: "checks")).buttonStyle(DashboardLinkStyle())
                    }
                    // Why an inbox item is there, such as a review request.
                    if entry.row != nil { Text(entry.note).font(.rlMeta).foregroundStyle(Color.rlMuted) }
                }
                section("Files changed", "doc.text.magnifyingglass", .rlAccent) {
                    DiffPreview(account: account, pr: pr).id(pr.url)
                }
                if size != nil || !pr.branch.isEmpty {
                    section("Change", "plusminus", .secondary) {
                        if let size {
                            Text("\(size.files) \(size.files == 1 ? "file" : "files") · +\(size.additions) −\(size.deletions)")
                        }
                        if !pr.branch.isEmpty { Text(verbatim: "\(pr.branch) → \(pr.base)").font(.callout.monospaced()) }
                    }
                }
            }
            .frame(maxWidth: 1200, alignment: .leading)
            .padding(18)
            .frame(maxWidth: .infinity)
        }
        // CI reruns can change failures without touching the PR's updatedAt.
        .task(id: PullRefresh(url: pr.url, snapshot: account.updated)) {
            await account.loadChangeSize(pr)
        }
    }

    private func detail(_ entry: Entry, _ issue: Issue) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let by = issue.author.isEmpty ? "" : " by \(issue.author)"
                let when = issue.created.map { " · opened \($0.formatted(.relative(presentation: .named)))" } ?? ""
                header(entry, title: issue.title.isEmpty ? issue.label : issue.title,
                       subtitle: "\(issue.repo) #\(String(issue.number))\(by)\(when)")
                section("Status", "info.circle", .rlAccent) {
                    Text("No comments yet")
                    Link("Open issue on GitHub ↗", destination: issue.url).buttonStyle(DashboardLinkStyle())
                }
            }
            .frame(maxWidth: 1200, alignment: .leading)
            .padding(18)
            .frame(maxWidth: .infinity)
        }
    }

    private func subtitle(_ repo: Repo) -> String {
        guard repo.alerts.count > 0 else { return status(repo) }
        // Having no checks says nothing about the alerts.
        return repo.checks == .none ? repo.alertSummary : "\(repo.alertSummary) · \(status(repo))"
    }

    /// Straight to what is wrong, unless you came to look at releases.
    private func mainAction(_ repo: Repo) -> (title: String, url: URL)? {
        switch dashboard.filter {
        case .releases: nil
        default:
            if repo.isBillingBlocked {
                ("Check billing", repo.billingPage(account: account.snapshot?.account))
            } else if repo.checks == .failing {
                ("View failing check", repo.failedChecks.compactMap(\.url).first ?? repo.url.appending(path: "actions"))
            } else if repo.alerts.count > 0 {
                ("View security alerts", repo.url.appending(path: "security/dependabot"))
            } else {
                nil
            }
        }
    }

    private func header(_ entry: Entry, title: String, subtitle: String,
                        stars: Int? = nil, forks: Int? = nil,
                        action: (title: String, url: URL)? = nil) -> some View {
        let name = HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: entry.symbol, color: entry.color, size: 44).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 21, weight: .bold)).textSelection(.enabled)
                subtitleLine(subtitle, stars: stars, forks: forks)
            }
        }
        let primary = Button(action.map { "\($0.title) ↗" } ?? "Open on GitHub") { openURL(action?.url ?? entry.url) }
            .buttonStyle(AccentButtonStyle())
            .accessibilityLabel(action?.title ?? "Open on GitHub")
        @ViewBuilder func others() -> some View {
            if action != nil {
                Button("Open repository ↗") {
                    openURL(account.snapshot?.repos.first { $0.id == entry.repo }?.url ?? entry.url)
                }
                .accessibilityLabel("Open repository")
            }
            if let row = entry.row { SnoozeMenu(account: account, row: row) }
            if entry.row?.group == nil { muteButton(entry.repo) }
        }
        let buttons = HStack {
            primary
            others().menuStyle(.button).buttonStyle(AccentButtonStyle(isQuiet: true)).menuIndicator(.hidden)
        }
        .fixedSize()
        // For a narrow window: everything but the main action goes into one menu.
        let fewer = HStack {
            primary
            SwiftUI.Menu { others() } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).buttonStyle(AccentButtonStyle(isQuiet: true)).menuIndicator(.hidden)
                .accessibilityLabel("More actions")
        }
        .fixedSize()
        // Buttons sit at the right; below the name when the column is narrow.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                name
                Spacer()
                buttons
            }
            VStack(alignment: .leading, spacing: 10) {
                name
                buttons
            }
            VStack(alignment: .leading, spacing: 10) {
                name
                fewer
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    @ViewBuilder private func subtitleLine(_ subtitle: String, stars: Int?, forks: Int?) -> some View {
        if stars == nil && forks == nil {
            Text(subtitle).foregroundStyle(Color.rlMuted)
        } else {
            // Keep counts beside the status when one line fits; drop them onto their own line before wrapping awkwardly.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    Text(subtitle)
                    repoCounts(stars: stars, forks: forks, leadingDot: true)
                }
                .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(subtitle)
                    repoCounts(stars: stars, forks: forks, leadingDot: false)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            .foregroundStyle(Color.rlMuted)
        }
    }

    private func repoCounts(stars: Int?, forks: Int?, leadingDot: Bool) -> some View {
        HStack(spacing: 5) {
            if let stars {
                if leadingDot { Text("·").accessibilityHidden(true) }
                repoCount(stars, symbol: "star", singular: "star", plural: "stars")
            }
            if let forks {
                if leadingDot || stars != nil { Text("·").accessibilityHidden(true) }
                repoCount(forks, symbol: "arrow.triangle.branch", singular: "fork", plural: "forks")
            }
        }
    }

    private func repoCount(_ count: Int, symbol: String, singular: String, plural: String) -> some View {
        Label(count.formatted(), systemImage: symbol)
            .monospacedDigit()
            .accessibilityLabel("\(count.formatted()) \(count == 1 ? singular : plural)")
    }

    @ViewBuilder private func pullRequests(_ repo: Repo) -> some View {
        if !repo.pullRequests.isEmpty {
            section("Pull requests", "arrow.triangle.pull", .secondary) {
                ForEach(repo.pullRequests, id: \.url) { pr in
                    let state = look(Check(name: "", state: pr.checks))
                    Link(destination: pr.url) {
                        HStack(spacing: 8) {
                            Image(systemName: state.symbol).foregroundStyle(state.color).frame(width: 18)
                                .accessibilityLabel("Checks: \(state.label)")
                            Text(verbatim: name(pr))
                            Spacer()
                            if let trouble = pr.trouble { Text(trouble).font(.rlMeta).foregroundStyle(Color.rlMuted) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func name(_ pr: PullRequest) -> String {
        pr.title.isEmpty ? "Pull request #\(pr.number)" : "#\(pr.number) \(pr.title)"
    }

    private func failures(_ repo: Repo) -> some View {
        section("Why it is failing", "xmark.octagon.fill", .rlDanger) {
            ForEach(Array(repo.failedChecks.enumerated()), id: \.offset) { offset, check in
                if offset > 0 { Divider() }
                VStack(alignment: .leading, spacing: 6) {
                    let reason = check.id.flatMap { account.reasons[$0] }
                    let log = check.id.flatMap { account.logs[$0] }
                    let summary = log?.rootError ?? reason?.messages.first ?? reason?.step ?? "No error summary available"
                    Text(verbatim: summary).font(.rlHeading).textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                    HStack {
                        Text(verbatim: check.name).fontWeight(.semibold)
                        if let url = check.url, !check.isBillingBlocked { Link("View log", destination: url).buttonStyle(DashboardLinkStyle()) }
                        ignoreButton(repo, check)
                    }
                    if let reason = check.id.flatMap({ account.reasons[$0] }) {
                        if let step = reason.step {
                            Text(verbatim: "Failed at step: \(step)").foregroundStyle(Color.rlMuted)
                        }
                        ForEach(Array(reason.messages.filter { $0 != summary }.enumerated()), id: \.offset) { _, message in
                            Text(verbatim: message)
                                .font(.rlBody.monospaced()).textSelection(.enabled)
                                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.rlDanger.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    if let log = check.id.flatMap({ account.logs[$0] }) {
                        logView(log)
                        if log == .failed || log == .needsPermission {
                            Button("Retry log") { Task { await account.explain(repo) } }
                        }
                    } else if !check.isBillingBlocked {
                        Link("No inline log · Open checks ↗", destination: check.url ?? repo.url.appending(path: "actions")).buttonStyle(DashboardLinkStyle())
                    }
                }
            }
            ForEach(repo.isBillingBlocked ? [] : workflowRuns(repo), id: \.self) { run in
                PreviousRun(account: account, repo: repo.id, run: run)
            }
        }
    }

    @ViewBuilder private func logView(_ log: GitHub.JobLog) -> some View {
        switch log {
        case .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Reading log…").font(.callout).foregroundStyle(Color.rlMuted)
            }
        case .text(let text):
            Text("Failure excerpt").font(.rlMeta).foregroundStyle(Color.rlMuted)
            Text(verbatim: text)
                .font(.rlBody.monospaced()).lineSpacing(3).textSelection(.enabled)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.rlMuted.opacity(0.09), in: RoundedRectangle(cornerRadius: 6))
        case .needsPermission:
            Text("To see the log here, allow Repolark to read Actions on GitHub.").font(.callout).foregroundStyle(Color.rlMuted)
            Link("Review access ↗", destination: URL(string: "https://github.com/settings/installations")!).buttonStyle(DashboardLinkStyle())
        case .gone:
            Text("GitHub no longer has this log.").font(.callout).foregroundStyle(Color.rlMuted)
        case .failed:
            Text("Couldn't read the log.").font(.callout).foregroundStyle(Color.rlMuted)
        }
    }

    private func releases(_ repo: Repo) -> some View {
        let history = account.releases[repo.id]
        let log = account.downloadLog[repo.id] ?? []
        let today = log.gained(days: 1)
        let week = log.gained(days: 7)
        return section("Releases", "tag.fill", .secondary) {
            if let failure = account.releaseErrors[repo.id] {
                Label("Releases unavailable · \(failure)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.rlWarning)
                Text("Last successful sync · \(account.syncDates["Releases · " + repo.id]?.formatted() ?? "Never recorded")")
                    .font(.rlMeta)
                Link("Check Contents read access ↗", destination: URL(string: "https://github.com/settings/installations")!).buttonStyle(DashboardLinkStyle())
                Button("Retry releases") { Task { await account.loadReleases(repo) } }
            }
            DownloadTrend(samples: log)
            if let history {
                Text(history.total > history.recent.count
                     ? "\(history.downloads) downloads in the newest \(history.recent.count) of \(history.total) releases"
                     : "\(history.downloads) downloads in \(history.total) \(history.total == 1 ? "release" : "releases")")
                    .foregroundStyle(Color.rlMuted)
                if let today, let week {
                    // Two numbers only once we have watched for longer than a day.
                    let longer = week.since < today.since ? " · +\(week.total) since \(day(week.since))" : ""
                    Label("+\(today.total) since \(day(today.since))\(longer)", systemImage: "chart.line.uptrend.xyaxis")
                        .fontWeight(.semibold)
                } else {
                    Text("New downloads will show up here.").font(.rlMeta).foregroundStyle(Color.rlMuted)
                }
                ForEach(Array(history.recent.enumerated()), id: \.element.url) { _, release in
                    Divider()
                    releaseRow(release, isLatest: release.url == repo.latestRelease?.url, new: week?.byTag[release.tag] ?? 0)
                }
            } else if let latest = repo.latestRelease {
                // Shown until the history arrives, or if it cannot be read.
                Link("Latest: \(latest.tag)", destination: latest.url).buttonStyle(DashboardLinkStyle())
            }
            Link("Open releases on GitHub", destination: repo.url.appending(path: "releases")).buttonStyle(DashboardLinkStyle())
        }
    }

    private func releaseRow(_ release: Release, isLatest: Bool, new: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Link(release.tag, destination: release.url).fontWeight(.semibold).buttonStyle(DashboardLinkStyle())
                if isLatest || release.isPrerelease {
                    let color = Color.rlMuted
                    Text(isLatest ? "Latest" : "Pre-release").font(.rlMeta.weight(.semibold)).foregroundStyle(color)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(color.opacity(0.16), in: Capsule())
                }
                if let date = release.date {
                    Text(date.formatted(date: .abbreviated, time: .omitted)).font(.rlMeta).foregroundStyle(Color.rlMuted)
                }
                Spacer()
                if new > 0 {
                    Text("+\(new) this week").font(.rlMeta.weight(.semibold)).monospacedDigit()
                }
                Label("\(release.downloads)", systemImage: "arrow.down.circle")
                    .monospacedDigit().accessibilityLabel("\(release.downloads) downloads")
            }
            ForEach(release.downloadFiles, id: \.name) { file in
                HStack {
                    Text(verbatim: file.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(file.downloads)").monospacedDigit()
                }
                .font(.rlMeta).foregroundStyle(Color.rlMuted)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func alerts(_ repo: Repo) -> some View {
        let packages = repo.riskyPackages
        let count = repo.alerts.count
        // GitHub may send fewer alerts than it counts; then the number of dependencies is unknown.
        let across = repo.advisories.count == count
            ? " across \(packages.count) \(packages.count == 1 ? "dependency" : "dependencies")" : ""
        return section("\(count) alert\(count == 1 ? "" : "s")\(across)", "shield.lefthalf.filled", repo.alerts.isSerious ? .rlDanger : .rlWarning) {
            ForEach(Array(packages.prefix(5).enumerated()), id: \.offset) { offset, package in
                if offset > 0 { Divider() }
                HStack(alignment: .top, spacing: 10) {
                    severityTag(package.worst)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: package.count > 1 ? "\(package.name) · \(package.count) alerts" : package.name)
                            .fontWeight(.semibold)
                        fixLine(package)
                        Text(verbatim: package.summary).foregroundStyle(Color.rlMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Link(packages.count > 5 ? "See all \(packages.count) packages on GitHub" : "Open alerts on GitHub",
                 destination: repo.url.appending(path: "security/dependabot")).buttonStyle(DashboardLinkStyle())
        }
    }

    private func severityTag(_ severity: Severity?) -> some View {
        let look: (String, Color) = switch severity {
        case .critical: ("Critical", .rlDanger)
        case .high: ("High", .orange)
        case .moderate: ("Moderate", .rlWarning)
        case .low: ("Low", .gray)
        case nil: ("Unknown", .gray)
        }
        // Primary text: orange and grey on their own tint are too faint to read in light mode.
        return Text(look.0).font(.rlMeta.weight(.semibold))
            .frame(width: 70).padding(.vertical, 3)
            .background(look.1.opacity(0.24), in: Capsule())
    }

    /// Everything that is not a failure: passing, running and ignored checks.
    private func otherChecks(_ repo: Repo) -> some View {
        // Ignored first, so Stop Ignoring is easy to find.
        let others = repo.checkRuns.filter { $0.state != .failing || $0.isIgnored }
            .sorted { $0.isIgnored && !$1.isIgnored }
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(others.enumerated()), id: \.offset) { _, check in
                    HStack {
                        let state = look(check)
                        Image(systemName: state.symbol).foregroundStyle(state.color).frame(width: 18)
                            .accessibilityLabel(state.label)
                        if let url = check.url { Link(check.name, destination: url).buttonStyle(DashboardLinkStyle()) } else { Text(check.name) }
                        ignoreButton(repo, check)
                    }
                }
                if !repo.hasAllChecks {
                    Text("Not every check is listed, so ignoring cannot turn this one green.")
                        .font(.rlMeta).foregroundStyle(Color.rlMuted)
                }
            }
            .padding(.top, 8)
        } label: {
            // Same heading as the other cards.
            Label(others.count == 1 ? "1 other check" : "\(others.count) other checks", systemImage: "checklist")
                .font(.headline).labelStyle(.titleAndIcon).foregroundStyle(.primary)
        }
        .padding(16)
        .card()
    }

    @ViewBuilder private func ignoreButton(_ repo: Repo, _ check: Check) -> some View {
        if check.isIgnored {
            Button("Stop Ignoring") { account.setIgnored(repo.id, check.name, false) }
                .controlSize(.small).accessibilityLabel("Stop ignoring \(check.name)")
        } else if check.state == .failing {
            Button("Ignore") { account.setIgnored(repo.id, check.name, true) }
                .buttonStyle(AccentButtonStyle(isQuiet: true)).accessibilityLabel("Ignore \(check.name)")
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
            .font(.rlHeading).accessibilityAddTraits(.isHeader)
            content().labeledContentStyle(DetailRow())
        }
        .padding(16)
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
            (repo.isBillingBlocked ? "GitHub has not run \(repo.defaultBranch)'s checks" : "\(repo.defaultBranch) is failing") + (repo.failingSince.map { " since \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
        case .running: "\(repo.defaultBranch) is running"
        case .none: repo.isIncomplete ? "Check status unavailable" : repo.checkRuns.isEmpty
            ? "No checks reported on \(repo.defaultBranch)" : "No pass or fail result on \(repo.defaultBranch)"
        }
    }

    private func look(_ check: Check) -> (symbol: String, color: Color, label: String) {
        if check.isIgnored { return ("eye.slash", .secondary, "Ignored") }
        return switch check.state {
        case .failing: ("xmark.octagon.fill", .rlDanger, "Failing")
        case .passing: ("checkmark.circle.fill", .rlGood, "Passing")
        case .running: ("clock.fill", .secondary, "Running")
        case .none: ("minus.circle", .secondary, "No result")
        }
    }

    static func title(_ filter: RepoFilter) -> String {
        switch filter {
        case .reviews: "Review queue"
        case .inbox: "Inbox"
        case .broken: "Broken"
        case .dependencyUpdates: "Dependencies"
        case .withPullRequests: "Pull Requests"
        case .releases: "Releases"
        case .healthy: "Healthy"
        case .all: "All Repositories"
        case .muted: "Muted"
        }
    }

    private func symbol(_ filter: RepoFilter) -> String {
        switch filter {
        case .reviews: "person.crop.circle"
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
        case .broken: ("xmark.octagon.fill", .rlDanger, "Broken")
        case .check: ("exclamationmark.triangle.fill", .rlWarning, "Worth a look")
        case .pullRequestsOpen: ("arrow.triangle.pull", .secondary, "Pull requests open")
        case .running: ("clock.fill", .secondary, "Running")
        case .incomplete: ("questionmark.circle", .rlWarning, "Could not read everything")
        case .healthy: ("checkmark.circle.fill", .rlGood, "Healthy")
        case .alertsUnknown: ("questionmark.circle", .secondary, "Passing, alerts unknown")
        case .noChecks: ("minus.circle", .secondary, "No checks")
        }
    }
}

/// Names in one column, values in the next, so they can be read down.
private struct DetailRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            configuration.label.foregroundStyle(Color.rlMuted).frame(minWidth: 88, idealWidth: 132, maxWidth: 150, alignment: .leading)
            configuration.content.layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// An AppKit field, so ⌘F can put the cursor in it on macOS 14.
private struct SearchField: NSViewRepresentable {
    @Binding var text: String
    let requests: Int
    let prompt: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        // The tall rounded box the App Store has.
        field.controlSize = .large
        field.font = .systemFont(ofSize: 14)
        field.sendsSearchStringImmediately = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed)
        context.coordinator.requests = requests
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        field.setAccessibilityLabel(prompt)
        context.coordinator.text = $text
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [
            .foregroundColor: NSColor(Color.rlMuted)
        ])
        if context.coordinator.requests != requests {
            context.coordinator.requests = requests
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor final class Coordinator: NSObject {
        var text: Binding<String>
        var requests = 0
        init(text: Binding<String>) { self.text = text }
        @objc func changed(_ field: NSSearchField) { text.wrappedValue = field.stringValue }
    }
}

private extension View {
    // shortcut: macOS 14 keeps the stretched title, so double-click there still does nothing; drop when the app needs 15.
    @ViewBuilder func hidingToolbarTitle() -> some View {
        if #available(macOS 15, *) { toolbar(removing: .title) } else { self }
    }
}
