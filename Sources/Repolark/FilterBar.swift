import RepolarkCore
import SwiftUI

struct Criteria: Codable, Equatable {
    var severity: Severity?
    var days = 0
    var repository = ""
    var owner = ""

    func matches(_ repo: String, severity worst: Severity?, date: Date?) -> Bool {
        (severity == nil || severity == worst)
            && (repository.isEmpty || repo.localizedCaseInsensitiveContains(repository))
            && (owner.isEmpty || String(repo.prefix { $0 != "/" }).localizedCaseInsensitiveCompare(owner) == .orderedSame)
            && (days == 0 || (date?.timeIntervalSinceNow ?? 0) <= -Double(days) * 86400)
    }
}

private struct SavedView: Codable {
    let section: RepoFilter
    let search: String
    let criteria: Criteria
}

struct FilterBar: View {
    private final class StateModel: ObservableObject {
        @Published var editing = false
        @Published var name = ""
        @Published var pending = [Row]()
        @Published var days = 1
    }
    @StateObject private var state = StateModel()

    let account: Account
    @Bindable var dashboard: Dashboard
    let rows: [Row]
    let matches: Int
    @AppStorage private var data: Data

    init(account: Account, login: String, dashboard: Dashboard, rows: [Row], matches: Int) {
        self.account = account
        self.dashboard = dashboard
        self.rows = rows
        self.matches = matches
        _data = AppStorage(wrappedValue: Data(), Self.storageKey(login: login, demo: account.isDemo))
    }

    static func storageKey(login: String, demo: Bool) -> String {
        demo ? "triageViews.demo" : "triageViews.github.\(login.lowercased())"
    }

    private var views: [String: SavedView] {
        get { (try? JSONDecoder().decode([String: SavedView].self, from: data)) ?? [:] }
        nonmutating set { if let encoded = try? JSONEncoder().encode(newValue) { data = encoded } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            controls
            let c = dashboard.criteria
            if c != Criteria() || !dashboard.search.isEmpty {
                let terms = [c.severity.map { "Worst alert · \(String(describing: $0))" },
                             c.days > 0 ? "Age ≥ \(c.days)d" : nil,
                             c.repository.isEmpty ? nil : "Repo contains \(c.repository)",
                             c.owner.isEmpty ? nil : "Owner \(c.owner)",
                             dashboard.search.isEmpty ? nil : "Search “\(dashboard.search)”"]
                HStack {
                    Text(terms.compactMap { $0 }.joined(separator: " · ")).font(.rlMeta)
                    Spacer()
                    Button("Reset") { dashboard.criteria = Criteria(); dashboard.search = "" }
                        .keyboardShortcut("r", modifiers: [.command, .shift])
                }
            }
            if let expiry = account.bulkUntil, expiry > Date() {
                TimelineView(.explicit([Date(), expiry])) { context in
                    if let notice = account.bulkNotice(at: context.date) {
                        HStack {
                            Text(notice)
                            Spacer()
                            Button("Undo") { account.undoBulk() }.accessibilityLabel("Undo bulk snooze")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .menuStyle(.button)
        .buttonStyle(AccentButtonStyle(isQuiet: true))
        .padding(.horizontal, 12).padding(.vertical, 10)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var controls: some View {
        HStack {
            Button { state.editing.toggle() } label: {
                let title = dashboard.criteria == Criteria() ? "Filters" : "\(matches) matches"
                ViewThatFits(in: .horizontal) {
                    Label(title, systemImage: "line.3.horizontal.decrease.circle")
                    Image(systemName: "line.3.horizontal.decrease.circle").accessibilityLabel(title)
                }
            }.popover(isPresented: $state.editing) { editor }
            Menu("Views") {
                ForEach(views.keys.sorted(), id: \.self) { key in
                    Button(key) {
                        guard let view = views[key] else { return }
                        dashboard.show(nil, in: view.section)
                        dashboard.search = view.search
                        dashboard.criteria = view.criteria
                    }
                }
                Menu("Delete view") {
                    ForEach(views.keys.sorted(), id: \.self) { key in
                        Button(key) { views[key] = nil }
                    }
                }.disabled(views.isEmpty)
                Button("Save current view…") { state.editing = true }
            }.fixedSize()
            Spacer()
            if !rows.isEmpty {
                Menu("Snooze all \(rows.count)") {
                    ForEach([1, 7], id: \.self) { duration in
                        Button("All \(rows.count) matches for \(duration == 1 ? "24 hours" : "7 days")") { state.days = duration; state.pending = rows }
                    }
                }.fixedSize()
            }
        }
        .confirmationDialog("Snooze all \(state.pending.count) matching inbox items for \(state.days == 1 ? "24 hours" : "7 days")? Includes items below the fold.",
                            isPresented: Binding(get: { !state.pending.isEmpty }, set: { if !$0 { state.pending = [] } }),
                            titleVisibility: .visible) {
            Button("Snooze all") { account.snooze(state.pending, days: state.days, bulk: true) }
            Button("Cancel", role: .cancel) { state.pending = [] }
        }
    }

    private var editor: some View {
        Form {
            Picker("Worst repo alert", selection: $dashboard.criteria.severity) {
                Text("Any").tag(Severity?.none)
                ForEach([Severity.critical, .high, .moderate, .low], id: \.rawValue) { level in
                    Text(String(describing: level).capitalized).tag(Optional(level))
                }
            }
            Picker("Age", selection: $dashboard.criteria.days) {
                Text("Any").tag(0)
                ForEach([1, 7, 30], id: \.self) { Text("\($0)+ days").tag($0) }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Age starts from").bold()
                Text("PR — last update")
                Text("Issue — creation")
                Text("Release — publication")
                Text("Repository — failure start, then oldest alert, then latest commit.")
                Text("With severity, use the oldest matching alert for repositories. Unknown dates are excluded.")
            }.font(.rlMeta).fixedSize(horizontal: false, vertical: true)
            TextField("Repository contains", text: $dashboard.criteria.repository)
            TextField("Owner", text: $dashboard.criteria.owner)
            Button("Clear filters") { dashboard.criteria = Criteria() }
            Divider()
            TextField("View name", text: $state.name)
            Button(views[state.name] == nil ? "Save view" : "Replace view") {
                views[state.name] = SavedView(section: dashboard.filter ?? .inbox, search: dashboard.search, criteria: dashboard.criteria)
                state.name = ""
                state.editing = false
            }.disabled(state.name.trimmingCharacters(in: .whitespaces).isEmpty)
        }.padding().frame(width: 440)
    }
}
