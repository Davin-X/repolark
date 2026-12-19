import SwiftUI

/// Signing in, shown by both the menu and the dashboard.
struct SignInView: View {
    let account: Account

    var body: some View {
        // A plain stack: ContentUnavailableView collapses to nothing in a menu bar window.
        VStack(spacing: 10) {
            if let code = account.code {
                Text("Enter this code on GitHub").font(.headline)
                Text(code.userCode).font(.system(.title, design: .monospaced).bold()).textSelection(.enabled)
                Text("It is already copied. Waiting for you to approve…")
                    .font(.rlMeta).foregroundStyle(Color.rlMuted)
                HStack {
                    Button("Open GitHub Again") { account.copyCodeAndOpenGitHub() }
                    Button("Cancel") { account.cancelSignIn() }
                }
            } else {
                Image(systemName: "bird").font(.largeTitle).foregroundStyle(Color.rlMuted).accessibilityHidden(true)
                Text("Not signed in").font(.headline)
                Text("Repolark only reads. It never changes your repositories.")
                    .font(.rlMeta).foregroundStyle(Color.rlMuted).multilineTextAlignment(.center)
                Button("Sign In with GitHub") { account.signIn() }.buttonStyle(AccentButtonStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}
