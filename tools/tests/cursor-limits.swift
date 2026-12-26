// Run: swiftc Shared/Model.swift App/Sources.swift tools/tests/cursor-limits.swift -o /tmp/cursor-limits-test && /tmp/cursor-limits-test
import Foundation

@main
enum CursorLimitsTests {
    static func main() throws {
        let start = "2026-12-25T21:47:29.893Z"
        let reset = "2027-01-01T21:47:29.893Z"
        let end = Fetch.isoDate(reset)!
        let now = end.addingTimeInterval(-3.5 * 86400)
        var pool: [String: Any] = ["isUnified": true, "usagePercent": 0,
                                   "currentPeriodStart": start, "nextResetTimestampUtc": reset]
        let first = CursorSource.sharedUsage(pool, now: now)!
        precondition(first.sharedCursorGrok == true && !first.hasShort && first.longName == "week")
        precondition(first.week.percent == 0 && first.week.resetsAt == end)
        precondition(first.week.windowSeconds == 604800)
        precondition(first.week.elapsedPercent(at: now, fallbackDuration: nil) == 50)
        precondition(CursorSource.sharedUsage(pool, now: end) == nil)

        pool["usagePercent"] = 34.25
        pool["currentPeriodStart"] = nil
        let active = CursorSource.sharedUsage(pool, now: now)!
        precondition(active.week.percent == 34.25 && active.week.windowSeconds == 604800)
        precondition(active.week.effectivePercent(at: end) == 0)
        precondition(active.failed("Offline").sharedCursorGrok == true)
        for bad in [Double.nan, -1, NSNull(), ""] as [Any] {
            pool["usagePercent"] = bad
            precondition(CursorSource.sharedUsage(pool, now: now) == nil)
        }
        pool["usagePercent"] = 50
        pool["isUnified"] = false // Legacy Grok Bot allowance is separate.
        precondition(CursorSource.sharedUsage(pool, now: now) == nil)
        pool["isUnified"] = true
        pool["nextResetTimestampUtc"] = nil
        precondition(CursorSource.sharedUsage(pool, now: now) == nil)

        var summary: [String: Any] = ["billingCycleStart": "2026-12-01T00:00:00Z",
                                      "billingCycleEnd": "2027-01-01T00:00:00Z",
                                      "individualUsage": ["plan": ["totalPercentUsed": 82]]]
        let month = CursorSource.parseUsage(summary)!
        precondition(month.sharedCursorGrok == false && !month.hasShort && month.longName == "month")
        precondition(month.week.percent == 82 && month.week.windowSeconds == 31 * 86400)
        precondition(month.week.resetsAt == Fetch.isoDate(summary["billingCycleEnd"]))
        summary["billingCycleStart"] = start
        summary["billingCycleEnd"] = reset
        summary["individualUsage"] = nil
        summary["teamUsage"] = ["pooled": ["used": 1, "limit": 4]]
        let team = CursorSource.parseUsage(summary)!
        precondition(team.longName == "week" && team.week.percent == 25 && team.week.resetsAt == end)
        precondition(CursorSource.parseUsage([:]) == nil)

        let both = ["kimi", "grok", "codex", "cursor"]
        let unified = Snapshot(usage: ["cursor": active])
        let decoded = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(unified))
        precondition(decoded.agentName("cursor") == "Cursor / Grok")
        precondition(decoded.displayAgents(both) == ["kimi", "cursor", "codex"])
        precondition(decoded.displayAgents(["cursor", "grok"]) == ["cursor"])
        precondition(decoded.displayAgents(["grok"]) == ["cursor"])
        let separate = Snapshot(usage: ["cursor": month])
        precondition(separate.displayAgents(both) == both)
        precondition(separate.agentName("cursor") == "Cursor" && separate.agentName("grok") == "Grok")
        let old = Data(#"{"usage":{"cursor":{"fiveHour":{},"week":{"percent":22},"longLabel":"month"}}}"#.utf8)
        let cached = try JSONDecoder().decode(Snapshot.self, from: old)
        precondition(!cached.sharesCursorGrok && cached["cursor"].week.percent == 22)
        print("Cursor / Grok limit regression checks passed")
    }
}
