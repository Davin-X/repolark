import AppKit
import Observation
import RepolarkCore
import RepolarkGitHub
import ServiceManagement

/// Sign-in state and the latest refresh. Lives with the app, because the dropdown closes at any click outside.
@MainActor @Observable final class Account {
    private(set) var snapshot: Snapshot?
    private(set) var updated: Date?
    private(set) var problem: String?
    private(set) var code: GitHub.DeviceCode?
    private(set) var isSignedIn = false
    private(set) var isBusy = false
    let isDemo: Bool
    private(set) var notificationsOff = false
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    /// "owner/name" of the repositories you do not want to hear about.
    private(set) var muted = Set(UserDefaults.standard.stringArray(forKey: "muted") ?? [])

    /// What to show and count.
    var visible: Snapshot? { snapshot?.muting(muted) }

    private var token: GitHub.Token?
    private var work: Task<Void, Never>?
    /// Goes up at every sign-in and sign-out, so a late answer for an old session is dropped.
    private var session = 0

    init(demo: Bool) {
        isDemo = demo
        if demo {
            snapshot = .demo
        } else if let saved = Keychain.load() {
            token = saved
            isSignedIn = true
            keepFresh()
        }
    }

    func signIn() {
        work?.cancel()
        problem = nil
        work = Task {
            do {
                let code = try await GitHub.requestCode()
                try Task.checkCancellation()
                self.code = code
                copyCodeAndOpenGitHub()
                let token = try await waitForApproval(code)
                self.code = nil
                self.token = token
                session += 1
                isSignedIn = true
                if !Keychain.save(token) { problem = "Could not save to the Keychain. You will have to sign in again next time." }
                keepFresh()
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self.code = nil
                problem = error.localizedDescription
            }
        }
    }

    func copyCodeAndOpenGitHub() {
        guard let code else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code.userCode, forType: .string)
        NSWorkspace.shared.open(code.verificationUri)
    }

    func cancelSignIn() {
        work?.cancel()
        code = nil
    }

    func signOut(because reason: String? = nil) {
        work?.cancel()
        session += 1
        Keychain.delete()
        // The next account starts fresh, without a burst of notifications.
        UserDefaults.standard.removeObject(forKey: "seen")
        token = nil
        snapshot = nil
        updated = nil
        isSignedIn = false
        isBusy = false
        problem = reason
    }

    func refresh() async {
        guard !isBusy, var current = token else { return }
        let started = session
        isBusy = true
        defer { if started == session { isBusy = false } }
        do {
            if current.needsRefresh {
                current = try await GitHub.refresh(current)
                guard started == session else { return }
                token = current
                _ = Keychain.save(current)
            }
            let fresh = try await GitHub.snapshot(current)
            guard started == session else { return }
            snapshot = fresh
            announce(fresh)
            updated = Date()
            problem = nil
        } catch is GitHub.SignedOut {
            guard started == session else { return }
            signOut(because: "GitHub signed you out. Sign in again.")
        } catch {
            guard started == session else { return }
            // The last good answer stays on screen, marked as old.
            problem = "Could not refresh. \(error.localizedDescription)"
        }
    }

    func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "Could not change Open at Login. \(error.localizedDescription)"
        }
        // macOS can hold it back until you allow it in System Settings.
        if on && SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        checkLoginItem()
    }

    /// It can also be changed in System Settings.
    func checkLoginItem() {
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setMuted(_ repo: String, _ isMuted: Bool) {
        if isMuted { muted.insert(repo) } else { muted.remove(repo) }
        if !isDemo { UserDefaults.standard.set(muted.sorted(), forKey: "muted") }
    }

    private func announce(_ fresh: Snapshot) {
        let seen = UserDefaults.standard.stringArray(forKey: "seen").map(Set.init)
        // Muted repositories are remembered too, so unmuting one does not announce old news.
        let found = news(in: fresh.repos, since: seen)
        UserDefaults.standard.set(found.remember.sorted(), forKey: "seen")
        for breakage in found.new where !muted.contains(breakage.repo) {
            Notifier.shared.post(breakage)
        }
    }

    private func keepFresh() {
        Task { notificationsOff = !(await Notifier.shared.allow()) }
        work = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    private func waitForApproval(_ code: GitHub.DeviceCode) async throws -> GitHub.Token {
        var wait = code.interval
        let deadline = Date().addingTimeInterval(Double(code.expiresIn))
        while Date() < deadline {
            try await Task.sleep(for: .seconds(wait))
            // A dropped request while you are over in the browser is not the end of the sign-in.
            switch (try? await GitHub.poll(code)) ?? .wait {
            case .signedIn(let token): return token
            case .wait: break
            case .slowDown: wait += 5
            case .failed(let message): throw SignInError(errorDescription: message)
            }
            try Task.checkCancellation()
        }
        throw SignInError(errorDescription: "The code expired. Try again.")
    }
}

private struct SignInError: LocalizedError {
    let errorDescription: String?
}
