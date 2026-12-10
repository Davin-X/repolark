import RepolarkCore
import SwiftUI

@main struct RepolarkApp: App {
    // shortcut: no provider yet, so only `--demo` has data; replace with GitHub sign-in after the spike.
    private let snapshot = CommandLine.arguments.contains("--demo") ? Snapshot.demo : nil

    var body: some Scene {
        MenuBarExtra {
            MenuView(snapshot: snapshot)
        } label: {
            let badge = snapshot.map { RepolarkCore.Menu($0).badge } ?? 0
            Image(systemName: "bird").accessibilityLabel("Repolark, \(badge) need you")
            if badge > 0 { Text("\(badge)") }
        }
        .menuBarExtraStyle(.window)
    }
}
