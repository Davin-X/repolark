import RepolarkCore
import SwiftUI

/// What changed while you were away. Used by the menu and the dashboard.
struct SinceCard: View {
    let changes: [Change]
    let markSeen: () -> Void
    let open: (Change) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Since you last looked").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Mark as seen", action: markSeen).buttonStyle(DashboardLinkStyle()).font(.callout)
            }
            ForEach(changes.prefix(4)) { row($0) }
            // @State needs Xcode to build, so the system keeps track of what is unfolded.
            if changes.count > 4 {
                DisclosureGroup("\(changes.count - 4) more") {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(changes.dropFirst(4)) { row($0) }
                    }
                    .padding(.top, 7)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func row(_ change: Change) -> some View {
        Button { open(change) } label: {
            HStack(spacing: 8) {
                let look = change.kind.look
                Image(systemName: look.symbol).foregroundStyle(look.color).frame(width: 18)
                    .accessibilityHidden(true)
                Text(verbatim: change.name).fontWeight(.semibold)
                Text(verbatim: change.message).foregroundStyle(Color.rlMuted)
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private extension Change.Kind {
    var look: (symbol: String, color: Color) {
        switch self {
        case .broke: ("xmark.octagon.fill", .rlDanger)
        case .newAlerts: ("exclamationmark.shield.fill", .rlWarning)
        case .fixed: ("checkmark.circle.fill", .rlGood)
        case .fewerAlerts: ("checkmark.shield.fill", .rlGood)
        case .release: ("tag.fill", .secondary)
        case .downloads: ("arrow.down.circle.fill", .secondary)
        }
    }
}
