import RepolarkCore
import SwiftUI

/// The top of the dashboard's sidebar: who you are and your totals.
struct ProfilePanel: View {
    let snapshot: Snapshot

    var body: some View {
        let pullRequests = snapshot.repos.reduce(0) { $0 + $1.pullRequests.count + $1.unlistedPullRequests }
        let alerts = snapshot.repos.reduce(0) { $0 + $1.alerts.count }
        let unread = snapshot.repos.filter { $0.alerts == .unavailable }.count
        VStack(spacing: 8) {
            VStack(spacing: 6) {
                AsyncImage(url: snapshot.avatar) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                }
                .frame(width: 40, height: 40)
                .clipShape(.circle)
                .accessibilityHidden(true)
                Link("@\(snapshot.account)", destination: URL(string: "https://github.com")!.appending(path: snapshot.account))
                    .font(.headline).foregroundStyle(.primary).lineLimit(1)
            }
            HStack(spacing: 0) {
                total("\(snapshot.repos.count)", "repos")
                total("\(pullRequests)", pullRequests == 1 ? "open PR" : "open PRs")
                // Alerts that could not be read are not zero: "–" for none read, "+" for some missing.
                total(unread == 0 ? "\(alerts)" : unread == snapshot.repos.count ? "–" : "\(alerts)+", "alerts")
                    .help(unread == 0 ? "Open security alerts" : "Alerts could not be read in \(unread) of your repositories")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
    }

    private func total(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct RefreshButton: View {
    let account: Account

    var body: some View {
        Button { Task { await account.refresh() } } label: {
            if account.isBusy {
                ProgressView().controlSize(.small).accessibilityLabel("Refreshing")
            } else {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        }
        .disabled(!account.isSignedIn || account.isBusy)
        .help(account.updated.map { "Refreshed \($0.formatted(date: .omitted, time: .shortened)). Refresh (⌘R)" } ?? "Refresh (⌘R)")
    }
}

enum Appearance: String, CaseIterable {
    case system, light, dark

    var next: Appearance { Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % Self.allCases.count] }

    var symbol: String {
        switch self {
        case .system: "desktopcomputer"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    @MainActor func apply() {
        NSApp.appearance = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Each click moves on: system, light, dark.
struct ThemeButton: View {
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        Button {
            appearance = appearance.next
            appearance.apply()
        } label: {
            Label("Theme: \(appearance.rawValue.capitalized)", systemImage: appearance.symbol)
        }
        .help("Theme: \(appearance.rawValue.capitalized). Click for \(appearance.next.rawValue.capitalized).")
    }
}
