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
    private(set) var syncDates: [String: Date] = Account.stored("syncDates") ?? [:]
    private(set) var updated: Date?
    /// By "owner/name".
    private(set) var releaseErrors: [String: String] = [:]
    private(set) var releases: [String: ReleaseHistory] = [:]
    /// Download counts over time, by "owner/name".
    private(set) var downloadLog: [String: [DownloadSample]] = Account.stored("appDownloads") ?? [:]
    /// How things were when you last looked, by "owner/name".
    private var looked: [String: Mark] = Account.stored("looked") ?? [:]
    private var downloadsChecked = Date.distantPast
    /// By check id. A finished run never changes, so each is asked once.
    private(set) var reasons: [String: FailureReason] = [:] { didSet { update() } }
    /// By check id, kept only while the app runs.
    private(set) var logs: [String: GitHub.JobLog] = [:]
    /// By pull request address.
    private(set) var changeSizes: [URL: ChangeSize] = [:]
    private(set) var problem: String?
    private(set) var code: GitHub.DeviceCode?
    private(set) var isSignedIn = false
    private(set) var isBusy = false
    let isDemo: Bool
    private(set) var notificationsOff = false
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    /// "owner/name" of the repositories you do not want to hear about.
    private(set) var muted = Set(UserDefaults.standard.stringArray(forKey: "muted") ?? []) { didSet { update() } }

    /// Inbox items you put away for a while.
    private var snoozed: [String: Snooze] = Account.stored("snoozed") ?? [:] { didSet { update() } }

    private func update() {
        snapshot = fetched?.explained(by: reasons).ignoring(ignored)
        var shown = snapshot?.muting(muted)
        shown?.snoozed = snoozed
        visible = shown
    }

    func snooze(_ row: Row, days: Int) {
        snooze([row], days: days)
    }

    private var bulkKeys = Set<String>()
    var bulkUntil: Date? {
        bulkKeys.compactMap { snoozed[$0]?.until }.max()
    }

    func bulkNotice(at now: Date) -> String? {
        guard let until = bulkUntil, until > now else { return nil }
        return "\(bulkKeys.count) snoozed until \(until.formatted(date: .abbreviated, time: .shortened))"
    }

    func undoBulk() {
        snoozed = snoozed.filter { !bulkKeys.contains($0.key) }
        store(snoozed, "snoozed")
        bulkKeys.removeAll()
    }

    func snooze(_ rows: [Row], days: Int, bulk: Bool = false) {
        var kept = snoozed.filter { $0.value.until > Date() }
        let until = Date().addingTimeInterval(Double(days) * 86400)
        for row in rows { kept[row.key] = row.snoozed(until: until) }
        let keys = Set(rows.map(\.key))
        if bulk {
            bulkKeys = keys
        } else {
            bulkKeys.subtract(keys)
        }
        bulkKeys.formIntersection(kept.keys)
        snoozed = kept
        store(snoozed, "snoozed")
    }

    func wakeSnoozed() {
        bulkKeys.removeAll()
        snoozed = [:]
        store(snoozed, "snoozed")
    }

    private var token: GitHub.Token?
    private var tokenUnsaved = false
    private var work: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    /// Goes up at every sign-in and sign-out, so a late answer for an old session is dropped.
    private var session = 0

    init(demo: Bool) {
        isDemo = demo
        // One time: old download counts included checksum files, so they and the marks made from them start over.
        if !demo, UserDefaults.standard.object(forKey: "downloads") != nil {
            looked = looked.mapValues { var mark = $0; mark.downloads = nil; return mark }
            store(looked, "looked")
            UserDefaults.standard.removeObject(forKey: "downloads")
        }
        if demo {
            fetched = .demo
            reasons = Snapshot.demoReasons
            logs = Snapshot.demoLogs
            releases = Snapshot.demoReleases
            changeSizes = Snapshot.demoChangeSizes
            changeSizes[URL(string: "https://github.com/octocat/cli/pull/9")!]?.failedChecks = [Check(name: "CLI integration tests", state: .failing)]
            downloadLog = Snapshot.demoDownloadLog
            looked = Snapshot.demoLooked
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
        UserDefaults.standard.removeObject(forKey: "looked")
        UserDefaults.standard.removeObject(forKey: "appDownloads")
        UserDefaults.standard.removeObject(forKey: "snoozed")
        bulkKeys.removeAll()
        snoozed = [:]
        UserDefaults.standard.removeObject(forKey: "syncDates")
        syncDates = [:]
        looked = [:]
        downloadLog = [:]
        downloadsChecked = .distantPast
        tokenUnsaved = false
        token = nil
        fetched = nil
        reasons = [:]
        logs = [:]
        releaseErrors = [:]
        releases = [:]
        changeSizes = [:]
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
            // Before anything is shown or announced, so a billing block is never called a broken build.
            // shortcut: if this one request fails, the block is announced as a failure; retry it if that is seen.
            await learn(fresh.repos.filter { $0.checks == .failing }, token: current)
            guard started == session else { return }
            let now = Date()
            syncDates["Repositories"] = now
            if fresh.inbox != nil { syncDates["Reviews"] = now }
            if fresh.inbox?.unansweredIssues != nil { syncDates["Issues"] = now }
            for repo in fresh.repos {
                if repo.alerts != .unavailable && !repo.hasUnreadAlerts { syncDates["Alerts · " + repo.id] = now }
                if !repo.isIncomplete && (repo.hasAllChecks || repo.checks == .none) { syncDates["Checks · " + repo.id] = now }
                if !repo.isIncomplete { syncDates["Repository · " + repo.id] = now }
            }
            store(syncDates, "syncDates")
            fetched = fresh
            if let visible {
                snoozed = RepolarkCore.Menu(visible).heldSnoozes
                bulkKeys.formIntersection(snoozed.keys)
                store(snoozed, "snoozed")
            }
            announce(snapshot ?? fresh)
            startMarks()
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

    func diff(_ pr: PullRequest) async throws -> String {
        guard let token else { throw CancellationError() }
        let started = session
        let text = try await GitHub.diff(pr, token: token)
        guard started == session else { throw CancellationError() }
        return text
    }

    func previousSuccess(_ repo: String, run: Int) async throws -> GitHub.Run? {
        guard let token else { throw CancellationError() }
        let started = session
        let result = try await GitHub.previousSuccess(repo: repo, run: run, token: token)
        guard started == session else { throw CancellationError() }
        return result
    }

    /// Finds out why the failed checks of one repository failed.
    func explain(_ repo: Repo) async {
        guard let token else { return }
        await learn([repo], token: token)
        let started = session
        // shortcut: the first five failed checks; the rest still link to their log.
        let wanted = repo.failedChecks.prefix(5).filter { check in
            // A job that never ran a step has no log, and other CI services keep theirs.
            guard let id = check.id, reasons[id]?.step != nil, GitHub.jobID(check.url, repo: repo.id) != nil else { return false }
            // Anything else is asked again: you may have allowed it since, or the network is back.
            return switch logs[id] {
            case .text, .gone: false
            default: true
            }
        }
        // All at once, so none looks empty while another loads.
        for check in wanted { logs[check.id!] = .loading }
        for check in wanted {
            let found = await GitHub.log(check, repo: repo.id, token: token)
            guard started == session else { return }
            logs[check.id!] = found
        }
    }

    private func learn(_ repos: [Repo], token: GitHub.Token) async {
        let ids = repos.flatMap(\.failedChecks).compactMap(\.id).filter { reasons[$0] == nil }
        let started = session
        // GitHub takes at most 100 ids at once.
        for first in stride(from: 0, to: ids.count, by: 100) {
            // If this fails the check still links to its log, and the next look asks again.
            guard let found = try? await GitHub.reasons(Array(ids[first...].prefix(100)), token: token), started == session else { return }
            reasons.merge(found) { $1 }
        }
    }

    /// Asked every time you open a repository, because download counts keep moving.
    func loadReleases(_ repo: Repo) async {
        guard repo.latestRelease != nil, let token else { return }
        let started = session
        let found: ReleaseHistory
        do {
            found = try await GitHub.releases(repo.id, token: token)
        } catch {
            guard started == session, !Task.isCancelled else { return }
            releaseErrors[repo.id] = error.localizedDescription
            return
        }
        guard started == session else { return }
        releaseErrors[repo.id] = nil
        syncDates["Releases · " + repo.id] = Date()
        store(syncDates, "syncDates")
        releases[repo.id] = found
        let counts = Dictionary(found.recent.map { ($0.tag, $0.downloads) }) { $1 }
        downloadLog[repo.id] = (downloadLog[repo.id] ?? []).recording(counts)
        store(downloadLog, "appDownloads")
        startMarks()
    }

    func loadChangeSize(_ pr: PullRequest) async {
        guard let token else { return }
        let started = session
        let found = try? await GitHub.changeSize(pr, token: token)
        guard started == session, !Task.isCancelled else { return }
        // Kept while asking so the view does not flicker; a failed request clears it, so old failed checks never linger.
        changeSizes[pr.url] = found
    }

    var changes: [Change] {
        guard let visible else { return [] }
        return RepolarkCore.changes(in: visible.repos, downloads: downloadTotals, since: looked)
    }

    private var downloadTotals: [String: Int] { downloadLog.compactMapValues { $0.last?.total } }

    private func startMarks() {
        guard let snapshot else { return }
        looked = filling(looked, from: snapshot.repos, downloads: downloadTotals)
        store(looked, "looked")
    }

    func markSeen() {
        guard let snapshot else { return }
        looked = marks(of: snapshot.repos, downloads: downloadTotals, after: looked)
        store(looked, "looked")
    }

    /// Counts are only known by asking, so ask now and then even if you open nothing.
    private func trackDownloads() async {
        guard let repos = visible?.repos, downloadsChecked.timeIntervalSinceNow < -3600,
              GitHub.rateLimit.withLock({ $0 })?.isLow() != true else { return }
        downloadsChecked = Date()
        // shortcut: one request per repository with releases, hourly; batch them if someone has hundreds.
        for repo in repos { await loadReleases(repo) }
    }

    private static func stored<Value: Decodable>(_ key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func store(_ value: some Encodable, _ key: String) {
        if !isDemo { UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key) }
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
        let found = news(in: fresh.repos, reviews: fresh.inbox?.reviewRequests, issues: fresh.inbox?.unansweredIssues,
                         since: seen, muted: muted, account: fresh.account)
        UserDefaults.standard.set(found.remember.sorted(), forKey: "seen")
        for breakage in found.new where !muted.contains(breakage.repo) {
            Notifier.shared.post(breakage)
        }
    }

    /// Ends the current wait: refreshes now, then keeps the new interval.
    func refreshIntervalChanged() { pause?.cancel() }

    private func keepFresh() {
        Task { notificationsOff = !(await Notifier.shared.allow()) }
        work = Task {
            while !Task.isCancelled {
                await refresh()
                await trackDownloads()
                let delay = refreshDelay(visible?.repos ?? [], limit: GitHub.rateLimit.withLock { $0 },
                                         minutes: UserDefaults.standard.integer(forKey: "refreshMinutes"))
                // Its own task, so a new interval can end the wait without cancelling a request.
                let pause = Task { _ = try? await Task.sleep(for: .seconds(delay)) }
                self.pause = pause
                await withTaskCancellationHandler { await pause.value } onCancel: { pause.cancel() }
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
