// Agent Monitor: a background menu bar app.
// • Fetches agent usage limits and writes a snapshot for the widget.
// • Watches session files written by agent hooks and shows who's waiting on you, in real time.
// • `AgentMonitor --hook <agent>` runs as a hook handler and exits (see Hook.swift).
import AppKit
import ServiceManagement
import WidgetKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var snapshot = SharedStore.load() ?? Snapshot()
    private var waiting = SessionStore.loadWaiting()
    private var loading = false
    private var cursorKeychainRequested = false
    private var refreshAgain = false   // a forced refresh (⟳, agent toggled) arrived mid-fetch
    // Claude's usage endpoint rate-limits aggressively: poll every 5 min, back off on 429.
    private static let claudeInterval: TimeInterval = 300
    private var claudeNext = Date.distantPast
    private var claudeBackoff: TimeInterval = 0
    // Poll Kimi, Grok and Cursor every minute.
    private static let pollInterval: TimeInterval = 60
    private var pollNext: [String: Date] = [:]
    private var pollBackoff: [String: TimeInterval] = [:]
    private static let polled: [(id: String, interval: TimeInterval, fetch: () async -> FetchOutcome)] = [
        ("kimi", pollInterval, KimiSource.fetch), ("cursor", pollInterval, { await CursorSource.fetch() }),
        ("grok", pollInterval, GrokSource.fetch),
        ("antigravity", 300, AntigravitySource.fetch),   // starts a whole CLI process, so less often
    ]
    private var lastLimitsReload = Date.distantPast
    private var lastShown: [String: String] = [:]

    /// Agents turned on in the menu: fetched, listed in the menu, and shown in widgets set to "Automatic".
    private var enabled: [String] {
        get {
            let saved = UserDefaults.standard.stringArray(forKey: "enabledAgents")
            let ids = saved ?? (["claude", "codex"] + (KimiSource.isInstalled ? ["kimi"] : [])
                                + (GrokSource.isInstalled ? ["grok"] : [])
                                + (CursorSource.isInstalled ? ["cursor"] : [])
                                + (AntigravitySource.isInstalled ? ["antigravity"] : []))
            return Provider.all.map(\.id).filter(ids.contains)
        }
        set { UserDefaults.standard.set(newValue, forKey: "enabledAgents") }
    }
    private var watcher: DispatchSourceFileSystemObject?
    private var reloadPending = false

    func applicationDidFinishLaunching(_ n: Notification) {
        enableNewAgents()
        // Don't re-hit the API on every relaunch (reinstalls, login) if the numbers are fresh.
        if let r = snapshot.claudeRetryAt { claudeNext = r }
        else if let f = snapshot.claude.fetchedAt { claudeNext = f.addingTimeInterval(Self.claudeInterval) }
        for p in Self.polled {
            if p.id == "cursor" && snapshot.usage[p.id]?.sharedCursorGrok == nil { continue }
            if let u = snapshot.usage[p.id], u.staleReason == nil, u.error == nil, let f = u.fetchedAt {
                pollNext[p.id] = f.addingTimeInterval(p.interval)
            }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent",
                                           accessibilityDescription: "Agent Monitor")
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        refresh()
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in self.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { _ in
            Task { @MainActor in self.refresh(); self.reloadSessions() }
        }

        startWatching()
        reloadSessions()
        listenForWidgetRefresh()
        // Ages tick and dead sessions get swept even when no hook fires.
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
            Task { @MainActor in self.reloadSessions() }
        }
        let urls = pendingURLs ?? []
        pendingURLs = nil
        if !urls.isEmpty { application(NSApp, open: urls) }
    }

    /// An agent this version adds is turned on once if it's installed; turning it off afterwards sticks.
    private func enableNewAgents() {
        let d = UserDefaults.standard
        let known = d.stringArray(forKey: "knownAgents") ?? ["claude", "codex", "kimi"]   // what 1.3 knew
        if d.stringArray(forKey: "enabledAgents") != nil {
            let installed: [String: Bool] = [
                "kimi": KimiSource.isInstalled, "grok": GrokSource.isInstalled, "cursor": CursorSource.isInstalled,
                "antigravity": AntigravitySource.isInstalled,
            ]
            let added = Provider.all.map(\.id).filter { !known.contains($0) && installed[$0] == true }
            if !added.isEmpty { enabled = enabled + added }
        }
        d.set(Provider.all.map(\.id), forKey: "knownAgents")
    }

    // MARK: usage limits

    func refresh(force: Bool = false) {
        guard !loading else { refreshAgain = refreshAgain || force; return }
        loading = true
        Task {
            let now = Date()
            let on = enabled
            var next = snapshot
            next.usage = next.usage.filter { on.contains($0.key) }   // hidden agents leave no stale numbers behind
            next.enabled = on

            if on.contains("claude") {
                var claude = snapshot.claude
                var lastGood = snapshot.claudeLastGood
                    ?? (snapshot.claude.hasData && snapshot.claude.error == nil ? snapshot.claude : nil)
                // Manual refresh skips the 5-min interval, but not a 429 backoff, and not more than every 20 s.
                let recent = snapshot.claude.fetchedAt.map { now.timeIntervalSince($0) < 20 } ?? false
                if (snapshot.usage["claude"] == nil && claudeBackoff == 0) || now >= claudeNext || (force && claudeBackoff == 0 && !recent) {
                    switch await ClaudeSource.fetch() {
                    case .ok(let u):
                        claude = u
                        lastGood = u
                        claudeBackoff = 0
                        claudeNext = now.addingTimeInterval(Self.claudeInterval)
                    case .failed(let reason, let rateLimited, let retryAfter, let auth):
                        if rateLimited {
                            claudeBackoff = claudeBackoff == 0 ? 300 : min(claudeBackoff * 2, 1800)
                            claudeNext = now.addingTimeInterval(max(retryAfter ?? 0, claudeBackoff))
                        } else {
                            claudeNext = now.addingTimeInterval(120)
                        }
                        // Keep showing the last good numbers (marked "as of …"), unless the user has to act (auth),
                        // or there are none.
                        if !auth, let good = lastGood { claude = good.failed(reason) }
                        else {
                            let at = claudeNext.formatted(date: .omitted, time: .shortened)
                            claude = AgentUsage(error: rateLimited ? "\(reason), retry at \(at)" : reason)
                        }
                    }
                }
                next["claude"] = claude
                next.claudeLastGood = lastGood
                next.claudeRetryAt = claudeNext
            }

            if on.contains("codex") {
                // Codex: live API; on failure whichever is newer, the last known numbers or the local logs
                // (re-read every time: when the API never works, the logs are the only live source).
                let prev = snapshot.codex
                var codex: AgentUsage
                if let api = await CodexSource.fetchAPI() { codex = api }
                else {
                    let last = prev.hasData && prev.error == nil ? prev : nil
                    let logs = CodexSource.fromLogs()
                    let lastAt = last?.fetchedAt ?? .distantPast, logsAt = logs?.fetchedAt ?? .distantPast
                    if let logs, logsAt > lastAt || last == nil { codex = logs }
                    else if let last { codex = last.staleReason == nil ? last.failed("Offline") : last }
                    else { codex = AgentUsage(error: "No data") }
                }
                next["codex"] = codex
            }

            for p in Self.polled where on.contains(p.id) {
                // Check Cursor first. A unified subscription needs no separate Grok CLI login.
                if p.id == "grok" && next.sharesCursorGrok {
                    next.usage.removeValue(forKey: p.id)
                    continue
                }
                let prev = snapshot.usage[p.id]
                let backoff = pollBackoff[p.id] ?? 0
                let allowCursorKeychain = p.id == "cursor" && cursorKeychainRequested
                if allowCursorKeychain { cursorKeychainRequested = false }
                let recent = prev?.fetchedAt.map { now.timeIntervalSince($0) < 20 } ?? false
                guard prev == nil || now >= (pollNext[p.id] ?? .distantPast) || (backoff == 0 && (allowCursorKeychain || (force && !recent))) else { continue }
                let outcome = allowCursorKeychain ? await CursorSource.fetch(allowKeychainPrompt: true) : await p.fetch()
                switch outcome {
                case .ok(let u):
                    next[p.id] = u
                    pollBackoff[p.id] = 0
                    pollNext[p.id] = now.addingTimeInterval(p.interval)
                case .failed(let reason, let rateLimited, let retryAfter, let auth):
                    if rateLimited {
                        let b = backoff == 0 ? 300 : min(backoff * 2, 1800)
                        pollBackoff[p.id] = b
                        pollNext[p.id] = now.addingTimeInterval(max(retryAfter ?? 0, b))
                    } else {
                        pollNext[p.id] = now.addingTimeInterval(auth ? 300 : 120)
                    }
                    if !auth, let prev, prev.hasData, prev.error == nil { next[p.id] = prev.failed(reason) }
                    else { next[p.id] = AgentUsage(error: reason) }
                }
            }

            next.enabled = next.displayAgents(on)
            next.updated = now
            snapshot = next
            SharedStore.save(snapshot)
            reloadLimitWidgets(now: now, force: force)
            loading = false
            if refreshAgain { refreshAgain = false; refresh(force: true) }
        }
    }

    /// What the limits widgets draw, minus the timestamps.
    private func shownState() -> [String: String] {
        var m = ["enabled": snapshot.enabled.joined(separator: ",")]
        for (id, u) in snapshot.usage {
            func p(_ l: Limit) -> String {
                let percent = l.percent.map { Int($0.rounded()) } ?? -1
                let reset = l.resetsAt.map { Int($0.timeIntervalSince1970 / 60) } ?? 0
                return "\(percent)@\(reset)/\(l.windowSeconds ?? 0)"
            }
            m[id] = "\(snapshot.agentName(id)) \(p(u.fiveHour)) \(p(u.week)) \(u.error ?? "") \(u.staleReason ?? "") \(u.longName)"
        }
        return m
    }

    /// Every reload makes WidgetKit re-render the widget the next time it's on screen, so a widget on another
    /// Space comes back blank for a moment. Reload when the numbers change; otherwise at most every 15 minutes
    /// (the "updated" badge), or right away after a manual refresh.
    private func reloadLimitWidgets(now: Date, force: Bool = false) {
        let shown = shownState()
        guard force || shown != lastShown || now.timeIntervalSince(lastLimitsReload) > 900 else { return }
        lastShown = shown
        lastLimitsReload = now
        WidgetCenter.shared.reloadTimelines(ofKind: "AgentMonitorWidget")
        WidgetCenter.shared.reloadTimelines(ofKind: "AgentLimitsCustom")
    }

    /// The widget's ⟳ button posts a Darwin notification (see Widget/RefreshIntent.swift).
    private func listenForWidgetRefresh() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let me = Unmanaged<AppDelegate>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in me.refresh(force: true) }
            },
            "com.pavelershov.agentmonitor.refresh" as CFString, nil, .deliverImmediately)
    }

    // MARK: sessions

    private func startWatching() {
        guard let dir = SessionStore.sessionsDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename],
                                                            queue: .main)
        src.setEventHandler { [weak self] in
            // Debounce bursts of hook writes.
            guard let self, !self.reloadPending else { return }
            self.reloadPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.reloadPending = false
                self.reloadSessions()
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    func reloadSessions() {
        var all = SessionStore.loadAll()
        // Sweep sessions whose agent process is gone (SessionEnd isn't guaranteed, e.g. closed terminal).
        all.removeAll { s in
            if let pid = s.pid, !Proc.isAlive(pid) { SessionStore.remove(s.id); return true }
            return false
        }
        // Claude desktop sessions: opening the session in the app after it finished counts as seen.
        for i in all.indices where all[i].agent == "claude" && all[i].state == .yourTurn && !all[i].isSeen {
            if let f = ClaudeDesktop.info(cliSessionId: all[i].sessionId)?.lastFocusedAt, f > all[i].since {
                SessionStore.markSeen(all[i].id)
                all[i].seenAt = Date()
            }
        }
        let now = Date()
        if HookInstaller.isInstalled(HookInstaller.codex) {
            let dismissed = UserDefaults.standard.dictionary(forKey: "codexDesktopDismissed") as? [String: Double] ?? [:]
            for var result in CodexDesktop.unreadSessions(since: now.addingTimeInterval(-SessionStore.yourTurnTTL)) {
                if let index = all.firstIndex(where: { $0.id == result.id }) {
                    let hook = all[index]
                    // Keep a current hook state or a blocker that is still in effect.
                    if hook.updated >= result.updated
                        || (hook.state.isBlocking && now.timeIntervalSince(hook.since) < SessionStore.blockingTTL) { continue }
                    all.remove(at: index)
                }
                result.seenAt = dismissed[result.id].map { Date(timeIntervalSince1970: $0) }
                all.append(result)
            }
        }
        let next = SessionStore.visible(all, now: now)
        updateStatusTitle(next)
        if next != waiting {
            waiting = next
            SessionStore.saveWaiting(next)
            WidgetCenter.shared.reloadTimelines(ofKind: "WaitingWidget")
            WidgetCenter.shared.reloadTimelines(ofKind: "AgentMonitorWidget")   // large size shows the list too
            WidgetCenter.shared.reloadTimelines(ofKind: "AgentLimitsCustom")
        }
    }

    private func updateStatusTitle(_ list: [AgentSession]) {
        guard let button = statusItem?.button else { return }
        if list.isEmpty { button.attributedTitle = NSAttributedString(string: ""); return }
        let blocking = list.contains { $0.state.isBlocking }
        let color: NSColor = blocking ? .systemRed : .labelColor
        button.attributedTitle = NSAttributedString(
            string: " \(list.count)",
            attributes: [.foregroundColor: color, .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)])
    }

    @objc private func jump(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? AgentSession { openSession(s) }
    }

    /// Jump to the session; a finished turn counts as seen and leaves the list.
    private func openSession(_ s: AgentSession) {
        Jumper.open(s)
        dismissFinished([s])
        reloadSessions()
    }

    @objc private func clearFinished() {
        dismissFinished(waiting)
        reloadSessions()
    }

    private func dismissFinished(_ sessions: [AgentSession]) {
        let defaults = UserDefaults.standard
        let key = "codexDesktopDismissed"
        let cutoff = Date().timeIntervalSince1970 - SessionStore.yourTurnTTL
        var dismissed = (defaults.dictionary(forKey: key) as? [String: Double] ?? [:]).filter { $0.value > cutoff }
        for s in sessions where s.state == .yourTurn {
            SessionStore.markSeen(s.id)
            if s.isCodexDesktopResult { dismissed[s.id] = s.since.timeIntervalSince1970 }
        }
        defaults.set(dismissed, forKey: key)
    }

    /// Widget taps arrive as agentmonitor://session/<id>.
    /// A widget tap can launch the app with the URL before applicationDidFinishLaunching has run.
    private var pendingURLs: [URL]? = []

    func application(_ application: NSApplication, open urls: [URL]) {
        guard pendingURLs == nil else { pendingURLs! += urls; return }
        for url in urls where url.scheme == "agentmonitor" && url.host == "session" {
            let id = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
            if let s = waiting.first(where: { $0.id == id }) ?? SessionStore.load(id) { openSession(s) }
        }
    }

    // MARK: menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date()

        func header(_ title: String) {
            let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            it.isEnabled = false
            menu.addItem(it)
        }

        header(waiting.isEmpty ? "Nothing is waiting on you" : "Waiting on you")
        for s in waiting {
            let it = NSMenuItem(title: "", action: #selector(jump(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = s
            let stateColor: NSColor = s.state.isBlocking ? .systemRed : .secondaryLabelColor
            let t = NSMutableAttributedString(string: "\(s.displayTitle)  ", attributes: [.font: NSFont.menuFont(ofSize: 0)])
            t.append(NSAttributedString(string: s.state.label, attributes: [.foregroundColor: stateColor]))
            let meta = s.displayTitle == s.project ? "" : "\(s.project) · "
            t.append(NSAttributedString(string: "  ·  \(meta)\(s.agentName) · \(ago(s.since, now: now))",
                                        attributes: [.foregroundColor: NSColor.tertiaryLabelColor]))
            if let d = s.detail {
                t.append(NSAttributedString(string: "\n\(d)", attributes: [
                    .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.menuFont(ofSize: 11)]))
            }
            it.attributedTitle = t
            it.toolTip = s.cwd
            menu.addItem(it)
        }

        if waiting.contains(where: { $0.state == .yourTurn }) {
            let clear = NSMenuItem(title: "Clear Finished", action: #selector(clearFinished), keyEquivalent: "")
            clear.target = self
            menu.addItem(clear)
        }

        menu.addItem(.separator())
        func line(_ name: String, _ u: AgentUsage) -> String {
            if let e = u.error { return "\(name): \(e)" }
            func p(_ l: Limit) -> String { l.effectivePercent().map { "\(Int($0.rounded()))%" } ?? "—" }
            let stale = u.staleNote.map { "   (\($0), \(u.staleReason ?? ""))" } ?? ""
            let short = u.hasShort ? "5h \(p(u.fiveHour))  ·  " : ""
            return "\(name):  \(short)\(u.longName) \(p(u.week))\(stale)"
        }
        for id in snapshot.displayAgents(enabled) { header(line(snapshot.agentName(id), snapshot[id])) }
        if let u = snapshot.updated { header("Updated " + u.formatted(date: .omitted, time: .shortened)) }

        menu.addItem(.separator())
        menu.addItem(withTitle: "Refresh", action: #selector(refreshAction), keyEquivalent: "r").target = self

        let agents = NSMenuItem(title: "Agents", action: nil, keyEquivalent: "")
        let agentsMenu = NSMenu()
        let on = enabled
        for p in Provider.all where p.id != "grok" || !snapshot.sharesCursorGrok {
            let it = NSMenuItem(title: snapshot.agentName(p.id), action: #selector(toggleAgent(_:)), keyEquivalent: "")
            it.target = self
            it.state = on.contains(p.id) ? .on : .off
            it.representedObject = p.id
            agentsMenu.addItem(it)
        }
        agentsMenu.addItem(.separator())
        let hint = NSMenuItem(title: "Small, medium and large widgets fit 3 agents, extra large all of them.\nPer-widget choice: add “Agent Limits (Custom)”, then Edit Widget", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        agentsMenu.addItem(hint)
        agents.submenu = agentsMenu
        menu.addItem(agents)

        let integrations = NSMenuItem(title: "Integrations", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for t in [HookInstaller.claude, HookInstaller.codex] {
            let on = HookInstaller.isInstalled(t)
            let it = NSMenuItem(title: on ? "\(t.name) hooks connected" : "Connect \(t.name)…",
                                action: #selector(toggleHooks(_:)), keyEquivalent: "")
            it.target = self
            it.state = on ? .on : .off
            it.representedObject = t.agent
            sub.addItem(it)
        }
        integrations.submenu = sub
        menu.addItem(integrations)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func toggleAgent(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var on = enabled
        if id == "cursor" && snapshot.sharesCursorGrok { on.removeAll { $0 == "grok" } }
        if on.contains(id) { on.removeAll { $0 == id } } else { on.append(id) }
        enabled = on
        refresh(force: true)
    }

    @objc private func refreshAction() {
        cursorKeychainRequested = enabled.contains("cursor")
        refresh(force: true)
        reloadSessions()
    }

    @objc private func toggleHooks(_ sender: NSMenuItem) {
        let t = (sender.representedObject as? String) == "codex" ? HookInstaller.codex : HookInstaller.claude
        let installed = HookInstaller.isInstalled(t)
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        if installed {
            alert.messageText = "Disconnect \(t.name)?"
            alert.informativeText = "Agent Monitor's hooks will be removed from \(t.path.path). Your other hooks stay untouched."
            alert.addButton(withTitle: "Disconnect")
        } else {
            alert.messageText = "Connect \(t.name)?"
            var info = "Agent Monitor will add hooks to \(t.path.path) so it can tell when \(t.name) is waiting for you. "
                + "Existing hooks are kept, and a backup is saved next to the file (.agentmonitor-backup)."
            if t.agent == "codex" {
                info += "\n\nCodex asks you to trust new hooks: run /hooks in Codex CLI, or open Settings → Hooks in the Codex app."
            } else {
                info += "\n\nApplies to new Claude Code sessions (restart running ones)."
            }
            alert.informativeText = info
            alert.addButton(withTitle: "Connect")
        }
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            if installed { try HookInstaller.uninstall(t) } else { try HookInstaller.install(t) }
            reloadSessions()
        } catch {
            let e = NSAlert(error: error)
            e.runModal()
        }
    }

    @objc private func toggleLogin() {
        let s = SMAppService.mainApp
        do {
            if s.status == .enabled { try s.unregister() } else { try s.register() }
        } catch {
            NSLog("login item: \(error)")
        }
    }
}

// Hook mode: handle one event and exit before any UI starts.
if let i = CommandLine.arguments.firstIndex(of: "--hook") {
    let agent = CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : "claude"
    Hook.run(agent: agent)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
