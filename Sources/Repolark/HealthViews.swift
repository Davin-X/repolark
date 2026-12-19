import RepolarkCore
import SwiftUI

extension Health {
    var look: (color: Color, label: String) {
        switch self {
        case .broken: (.rlDanger, "Broken")
        case .attention: (.rlWarning, "Worth a look")
        case .pullRequests: (.rlAccent, "Open pull requests")
        case .healthy: (.rlGood, "Healthy")
        case .running: (.rlAccent.opacity(0.5), "Running")
        case .noChecks: (.gray, "No CI")
        case .unknown: (.gray.opacity(0.5), "Unknown")
        }
    }
}

/// One segment per kind of health, with the numbers in text below.
struct HealthBar: View {
    let parts: [(health: Health, count: Int)]

    var body: some View {
        let total = max(parts.reduce(0) { $0 + $1.count }, 1)
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.health) { part in
                        part.health.look.color
                            .frame(width: max(2, (geometry.size.width - CGFloat(parts.count - 1) * 2)
                                              * CGFloat(part.count) / CGFloat(total)))
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            .accessibilityHidden(true) // the legend says the same in text
            // Wraps in the narrow menu, one line in the dashboard.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(parts, id: \.health) { part in
                    HStack(spacing: 5) {
                        Circle().fill(part.health.look.color).frame(width: 8, height: 8).accessibilityHidden(true)
                        Text(part.health.look.label).foregroundStyle(Color.rlMuted)
                        Text("\(part.count)").monospacedDigit()
                    }
                    .lineLimit(1)
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.rlMeta)
        }
    }
}
