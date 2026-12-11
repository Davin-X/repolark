import AppKit
import Observation
import RepolarkCore
import RepolarkGitHub
import ServiceManagement

/// Sign-in state and the latest refresh. Lives with the app, because the dropdown closes at any click outside.
@MainActor @Observable final class Account {
    /// As GitHub sent it, before ignored checks are taken out.
    private var fetched: Snapshot? { didSet { update() } }
    /// Stored, not computed: views read these many times per redraw.
    private(set) var snapshot: Snapshot?
    /// What to show and count.
    private(set) var visible: Snapshot?
    /// Check names you ignore, by "owner/name".
    private(set) var ignored = (UserDefaults.standard.dictionary(forKey: "ignored") as? [String: [String]] ?? [:])
        .mapValues(Set.init) { didSet { update() } }
    private(set) var updated: Date?
    /// By "owner/name".
    private(set) var releases: [String: ReleaseHistory] = [:]
    /// By check id. A finished run never changes, so each is asked once.
    private(set) var reasons: [String: FailureReason] = [:]
    private(set) var problem: String?
    private(set) var code: GitHub.DeviceCode?
    private(set) var isSignedIn = false
    private(set) var isBusy = false
    let isDemo: Bool
    private(set) var notificationsOff = false
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    /// "owner/name" of the repositories you do not want to hear about.
    private(set) var muted = Set(UserDefaults.standard.stringArray(forKey: "muted") ?? []) { didSet { update() } }

    private func update() {
        snapshot = fetched?.ignoring(ignored)
        visible = snapshot?.muting(muted)
    }

    private var token: GitHub.Token?
    private var tokenUnsaved = false
    private var work: Task<Void, Never>?
    /// Goes up at every sign-in and sign-out, so a late answer for an old session is dropped.
    private var session = 0

    init(demo: Bool) {
        isDemo = demo
        if demo {
            fetched = .demo
            reasons = Snapshot.demoReasons
            releases = Snapshot.demoReleases
            update() // didSet does not run in init
        } else if let saved = Keychain.load() {
            token = saved
            isSignedIn = true
            keepFresh()
        }
        Task {
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in }) {
                // The network needs a moment after waking.
                try? await Task.sleep(for: .seconds(5))
                await refresh()
            }
        }
    }

    /// Called when the menu opens.
    func refreshIfStale() {
        // No date means the first load failed, so that is stale too.
        guard updated.map({ $0.timeIntervalSinceNow < -60 }) ?? true else { return }
        Task { await refresh() }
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
                // The first refresh shows the warning.
                tokenUnsaved = !Keychain.save(token)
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
        UserDefaults.standard.removeObject(forKey: "failingSince")
        tokenUnsaved = false
        token = nil
        fetched = nil
        reasons = [:]
        releases = [:]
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
                tokenUnsaved = !Keychain.save(current)
            }
            let answer = try await GitHub.snapshot(current)
            guard started == session else { return }
            let since = UserDefaults.standard.dictionary(forKey: "failingSince") as? [String: Date] ?? [:]
            let (fresh, kept) = answer.remembering(since)
            UserDefaults.standard.set(kept, forKey: "failingSince")
            fetched = fresh
            announce(snapshot ?? fresh)
            updated = Date()
            problem = tokenUnsaved ? "Could not save to the Keychain. You will have to sign in again next time." : nil
        } catch is GitHub.SignedOut {
            guard started == session else { return }
            signOut(because: "GitHub signed you out. Sign in again.")
        } catch {
            guard started == session else { return }
            // The last good answer stays on screen, marked as old.
            problem = "Could not refresh. \(error.localizedDescription)"
        }
    }

    /// Finds out why the failed checks of one repository failed.
    func explain(_ repo: Repo) async {
        let ids = repo.failedChecks.compactMap(\.id).filter { reasons[$0] == nil }
        guard !ids.isEmpty, let token else { return }
        let started = session
        // If this fails the check still links to its log, and the next look asks again.
        guard let found = try? await GitHub.reasons(ids, token: token), started == session else { return }
        reasons.merge(found) { $1 }
    }

    /// Asked every time you open a repository, because download counts keep moving.
    func loadReleases(_ repo: Repo) async {
        guard repo.latestRelease != nil, let token else { return }
        let started = session
        guard let found = try? await GitHub.releases(repo.id, token: token), started == session else { return }
        releases[repo.id] = found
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

    func setIgnored(_ repo: String, _ check: String, _ isIgnored: Bool) {
        var checks = ignored[repo] ?? []
        if isIgnored { checks.insert(check) } else { checks.remove(check) }
        ignored[repo] = checks.isEmpty ? nil : checks
        if !isDemo { UserDefaults.standard.set(ignored.mapValues { $0.sorted() }, forKey: "ignored") }
    }

    private func announce(_ fresh: Snapshot) {
        let seen = UserDefaults.standard.stringArray(forKey: "seen").map(Set.init)
        // Muted repositories are remembered too, so unmuting one does not announce old news.
        let found = news(in: fresh.repos, reviews: fresh.inbox?.reviewRequests, since: seen)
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
                let running = visible?.repos.contains { $0.checks == .running } ?? false
                try? await Task.sleep(for: .seconds(running ? 60 : 300))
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
