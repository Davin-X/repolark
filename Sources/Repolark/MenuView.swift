import RepolarkCore
import SwiftUI

struct MenuView: View {
    let snapshot: Snapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let snapshot {
                content(snapshot, RepolarkCore.Menu(snapshot))
            } else {
                ContentUnavailableView("Not signed in", systemImage: "bird",
                                       description: Text("GitHub sign-in is not built yet."))
            }
            Divider()
            HStack {
                Spacer()
                Button("Quit Repolark") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(12)
        .frame(width: 340)
    }

    @ViewBuilder private func content(_ snapshot: Snapshot, _ menu: RepolarkCore.Menu) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text("@\(snapshot.account)").font(.headline)
                Text("^[\(snapshot.repos.count) repo](inflect: true) watched").font(.caption).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "person.crop.circle.fill").font(.largeTitle).foregroundStyle(.secondary)
        }
        if menu.isAllClear {
            Label("Nothing needs you", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        }
        section("Broken", menu.broken)
        section("Running", menu.running)
        section("Waiting on you", menu.waiting)
        Group {
            if menu.dependencyUpdates > 0 { Text("^[\(menu.dependencyUpdates) dependency update](inflect: true)") }
            if snapshot.inbox == nil { Text("Could not check review requests.") }
            if menu.unknownAlerts > 0 { Text("Alerts unavailable in ^[\(menu.unknownAlerts) repo](inflect: true).") }
        }
        .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private func section(_ title: String, _ rows: [Row]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title.uppercased()).font(.caption.bold()).foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(rows) { row in
                    Link(destination: row.url) {
                        HStack(spacing: 10) {
                            Image(systemName: symbol(row.kind)).foregroundStyle(color(row.kind)).frame(width: 18)
                            VStack(alignment: .leading) {
                                Text(row.title).fontWeight(.semibold)
                                Text(row.note).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(8)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func symbol(_ kind: Row.Kind) -> String {
        switch kind {
        case .broken: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .running: "clock.fill"
        case .review: "arrow.up.right.circle.fill"
        }
    }

    private func color(_ kind: Row.Kind) -> Color {
        switch kind {
        case .broken: .red
        case .warning: .orange
        case .running: .purple
        case .review: .blue
        }
    }
}
