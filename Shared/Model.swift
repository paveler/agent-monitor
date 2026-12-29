// Shared model: the menu bar app writes a snapshot, the widget reads it.
import Foundation

struct Limit: Codable, Equatable {
    var percent: Double?   // 0...100
    var resetsAt: Date?
    var windowSeconds: TimeInterval?

    /// If the window has already reset, treat usage as 0%.
    func effectivePercent(at now: Date = Date()) -> Double? {
        guard let p = percent else { return nil }
        if let r = resetsAt, r <= now { return 0 }
        return p
    }

    func elapsedPercent(at now: Date, fallbackDuration: TimeInterval?) -> Double? {
        guard let resetsAt, resetsAt > now,
              let duration = windowSeconds ?? fallbackDuration, duration.isFinite, duration > 0 else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        guard remaining.isFinite, remaining <= duration else { return nil }
        return (1 - remaining / duration) * 100
    }
}

struct AgentUsage: Codable, Equatable {
    var fiveHour = Limit()
    var week = Limit()          // the long window: weekly for Claude/Codex, monthly on some Kimi plans
    var error: String?          // shown when there's no data at all
    var fetchedAt: Date?        // when these numbers were current (API fetch or Codex log time)
    var staleReason: String?    // not live: last fetch failed or numbers came from Codex logs
    var longLabel: String?      // label of the long window when it isn't a week ("month")
    var sharedCursorGrok: Bool? // nil in snapshots predating unified plan detection

    var hasData: Bool { fiveHour.percent != nil || week.percent != nil }
    /// Some plans only report a weekly or monthly allowance.
    var hasShort: Bool { fiveHour.percent != nil || fiveHour.resetsAt != nil }
    var longName: String { longLabel ?? "week" }
    var longFallbackIsEstimated: Bool { longName == "month" && week.windowSeconds == nil }

    var longFallbackDuration: TimeInterval? {
        if longName == "week" { return 7 * 86400 }
        guard longFallbackIsEstimated, let end = week.resetsAt else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(byAdding: .month, value: -1, to: end).map { end.timeIntervalSince($0) }
    }

    /// "as of 16:15" when showing last known numbers after a failed fetch.
    var staleNote: String? {
        guard staleReason != nil, let f = fetchedAt else { return nil }
        return "as of " + f.formatted(date: .omitted, time: .shortened)
    }

    /// Keep the last good numbers when a fetch fails; only show an error if there's nothing to show.
    func failed(_ reason: String) -> AgentUsage {
        guard hasData, error == nil else { return AgentUsage(error: reason) }
        var u = self
        u.staleReason = reason
        return u
    }
}

/// The agents whose limits we track. Order here is the default order everywhere.
struct Provider: Equatable {
    let id: String
    let name: String
    let rgb: (Double, Double, Double)

    static func == (a: Provider, b: Provider) -> Bool { a.id == b.id }

    static let claude = Provider(id: "claude", name: "Claude", rgb: (0.85, 0.47, 0.34))   // terracotta
    static let codex = Provider(id: "codex", name: "Codex", rgb: (0.36, 0.62, 0.98))      // sky blue
    static let kimi = Provider(id: "kimi", name: "Kimi", rgb: (0.64, 0.50, 0.98))         // violet
    static let grok = Provider(id: "grok", name: "Grok", rgb: (0.30, 0.78, 0.66))         // teal
    static let cursor = Provider(id: "cursor", name: "Cursor", rgb: (0.91, 0.68, 0.32))       // amber
    static let antigravity = Provider(id: "antigravity", name: "Antigravity", rgb: (0.92, 0.50, 0.70)) // pink
    static let all = [claude, codex, kimi, grok, cursor, antigravity]

    static func get(_ id: String) -> Provider? { all.first { $0.id == id } }
    static func name(_ id: String) -> String { get(id)?.name ?? id.capitalized }
}

struct Snapshot: Codable, Equatable {
    var usage: [String: AgentUsage] = [:]
    var enabled: [String] = ["claude", "codex"]   // agents turned on in the menu (fetched and shown by default)
    var updated: Date?
    var claudeLastGood: AgentUsage?   // last successful Claude fetch: a failure never wipes the numbers
    var claudeRetryAt: Date?          // next allowed Claude fetch, survives relaunches (429 backoff)

    subscript(id: String) -> AgentUsage {
        get { usage[id] ?? AgentUsage(error: "No data yet") }
        set { usage[id] = newValue }
    }
    var claude: AgentUsage { self["claude"] }
    var codex: AgentUsage { self["codex"] }

    var sharesCursorGrok: Bool { usage["cursor"]?.sharedCursorGrok == true }

    func agentName(_ id: String) -> String {
        if sharesCursorGrok && (id == "cursor" || id == "grok") { return "Cursor / Grok" }
        return Provider.name(id)
    }

    /// Keep old widget selections and their order when the two IDs refer to one pool.
    func displayAgents(_ ids: [String]) -> [String] {
        var result: [String] = []
        for id in ids {
            let key = sharesCursorGrok && id == "grok" ? "cursor" : id
            if !result.contains(key) { result.append(key) }
        }
        return result
    }

    init(usage: [String: AgentUsage] = [:], enabled: [String] = ["claude", "codex"], updated: Date? = nil,
         claudeLastGood: AgentUsage? = nil, claudeRetryAt: Date? = nil) {
        self.usage = usage
        self.enabled = enabled
        self.updated = updated
        self.claudeLastGood = claudeLastGood
        self.claudeRetryAt = claudeRetryAt
    }

    private enum CodingKeys: String, CodingKey { case usage, enabled, updated, claudeLastGood, claudeRetryAt, claude, codex }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        usage = try c.decodeIfPresent([String: AgentUsage].self, forKey: .usage) ?? [:]
        // Up to 1.2.x the snapshot had fixed claude/codex fields.
        if usage.isEmpty {
            if let u = try c.decodeIfPresent(AgentUsage.self, forKey: .claude) { usage["claude"] = u }
            if let u = try c.decodeIfPresent(AgentUsage.self, forKey: .codex) { usage["codex"] = u }
        }
        enabled = try c.decodeIfPresent([String].self, forKey: .enabled) ?? ["claude", "codex"]
        updated = try c.decodeIfPresent(Date.self, forKey: .updated)
        claudeLastGood = try c.decodeIfPresent(AgentUsage.self, forKey: .claudeLastGood)
        claudeRetryAt = try c.decodeIfPresent(Date.self, forKey: .claudeRetryAt)
    }

    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(usage, forKey: .usage)
        try c.encode(enabled, forKey: .enabled)
        try c.encodeIfPresent(updated, forKey: .updated)
        try c.encodeIfPresent(claudeLastGood, forKey: .claudeLastGood)
        try c.encodeIfPresent(claudeRetryAt, forKey: .claudeRetryAt)
    }

    static let placeholder = Snapshot(
        usage: [
            "claude": AgentUsage(fiveHour: Limit(percent: 34, resetsAt: Date().addingTimeInterval(2 * 3600 + 840)),
                                 week: Limit(percent: 40, resetsAt: Date().addingTimeInterval(4 * 86400))),
            "codex": AgentUsage(fiveHour: Limit(percent: 8, resetsAt: Date().addingTimeInterval(4 * 3600)),
                                week: Limit(percent: 72, resetsAt: Date().addingTimeInterval(86400 + 5 * 3600))),
            "kimi": AgentUsage(fiveHour: Limit(percent: 47, resetsAt: Date().addingTimeInterval(3 * 3600)),
                               week: Limit(percent: 12, resetsAt: Date().addingTimeInterval(20 * 86400)), longLabel: "month"),
        ],
        updated: Date())
}

enum SharedStore {
    /// ~/Library/Application Support/AgentMonitor/snapshot.json (the real home, not the sandbox container).
    /// The widget gets read access via a temporary-exception entitlement, so no App Group / Team ID is needed.
    static var fileURL: URL? {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: dir))
            .appendingPathComponent("Library/Application Support/AgentMonitor/snapshot.json")
    }

    static func load() -> Snapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(Snapshot.self, from: data)
    }

    static func save(_ s: Snapshot) {
        guard let url = fileURL else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? enc.encode(s).write(to: url, options: .atomic)
    }
}

func remaining(_ d: Date?, now: Date) -> String {
    guard let d else { return "—" }
    let s = Int(d.timeIntervalSince(now))
    if s <= 0 { return "reset" }
    let days = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    if days > 0 { return "\(days)d \(h)h" }
    if h > 0 { return "\(h)h \(m)m" }
    return "\(m)m"
}
