import RepolarkCore
import SwiftUI

@main struct RepolarkApp: App {
    // Not @State: the app is created once, and the Command Line Tools cannot expand that macro.
    private let account = Account(demo: CommandLine.arguments.contains("--demo"))

    var body: some Scene {
        MenuBarExtra {
            MenuView(account: account)
        } label: {
            MenuBarLabel(account: account)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabel: View {
    let account: Account

    var body: some View {
        let badge = account.snapshot.map { RepolarkCore.Menu($0).badge } ?? 0
        Image(nsImage: birdIcon(singing: badge > 0)).accessibilityLabel("Repolark, \(badge) need you")
        if badge > 0 { Text("\(badge)") }
    }
}
