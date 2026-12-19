import RepolarkCore
import SwiftUI

struct SettingsView: View {
    let account: Account
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("refreshMinutes") private var refreshMinutes = 5

    var body: some View {
        Form {
            Section("General") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { appearance.apply() }
                Picker("Refresh every", selection: $refreshMinutes) {
                    ForEach(refreshChoices, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                }
                .onChange(of: refreshMinutes) { account.refreshIntervalChanged() }
                Text("While a build is running, it checks every minute.").font(.rlMeta).foregroundStyle(Color.rlMuted)
                Toggle("Open at Login", isOn: Binding(get: { account.opensAtLogin }, set: { account.setOpensAtLogin($0) }))
                if account.notificationsOff {
                    Text("Notifications are off. Turn them on in System Settings.").foregroundStyle(Color.rlMuted)
                }
            }
            Section("Muted repositories") {
                if account.muted.isEmpty {
                    Text("None. Right-click a repository to mute it.").foregroundStyle(Color.rlMuted)
                }
                ForEach(account.muted.sorted(), id: \.self) { repo in
                    LabeledContent(repo) {
                        Button("Unmute") { account.setMuted(repo, false) }.accessibilityLabel("Unmute \(repo)")
                    }
                }
            }
            Section("Ignored checks") {
                if account.ignored.isEmpty {
                    Text("None. Choose Ignore next to a failing check in the dashboard.").foregroundStyle(Color.rlMuted)
                }
                ForEach(account.ignored.keys.sorted(), id: \.self) { repo in
                    ForEach((account.ignored[repo] ?? []).sorted(), id: \.self) { check in
                        LabeledContent("\(repo): \(check)") {
                            Button("Stop Ignoring") { account.setIgnored(repo, check, false) }
                                .accessibilityLabel("Stop ignoring \(check) in \(repo)")
                        }
                    }
                }
            }
            if account.isSignedIn {
                Section("Account") {
                    LabeledContent(account.snapshot.map { "Signed in as @\($0.account)" } ?? "Signed in") {
                        Button("Sign Out") { account.signOut() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .tint(.rlAccent)
        .frame(width: 460, height: 460)
        .onAppear { account.checkLoginItem() }
    }
}
