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
        HStack {
            Button { state.editing.toggle() } label: {
                Label(dashboard.criteria == Criteria() ? "Filters" : "\(matches) matches", systemImage: "line.3.horizontal.decrease.circle")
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
                Menu("Snooze \(rows.count)") {
                    ForEach([1, 7], id: \.self) { duration in
                        Button(duration == 1 ? "One day" : "One week") { state.days = duration; state.pending = rows }
                    }
                }.fixedSize()
            }
        }
        .controlSize(.small).padding(8)
        .confirmationDialog("Snooze all \(state.pending.count) matching inbox items for \(state.days) day(s)?",
                            isPresented: Binding(get: { !state.pending.isEmpty }, set: { if !$0 { state.pending = [] } }),
                            titleVisibility: .visible) {
            Button("Snooze all") { account.snooze(state.pending, days: state.days) }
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
            Text("Uses PR update, issue creation, release date, or repo failure, oldest alert or last commit.")
                .font(.caption).foregroundStyle(.secondary)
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
        }.padding().frame(width: 340)
    }
}
