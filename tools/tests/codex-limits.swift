// Run: swiftc Shared/Model.swift App/Sources.swift tools/tests/codex-limits.swift -o /tmp/codex-limits-test && /tmp/codex-limits-test
import Foundation

@main
enum CodexLimitsTests {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let reset = now.addingTimeInterval(604_800)
        let weekly: [String: Any] = ["used_percent": 0, "limit_window_seconds": 604_800,
                                     "reset_at": reset.timeIntervalSince1970]
        let short: [String: Any] = ["used_percent": 23, "limit_window_seconds": 18_000,
                                    "reset_after_seconds": 3_600]

        // Weekly-only Pro response: the absent short window must not render as 5h.
        let pro = CodexSource.usage(from: ["primary_window": weekly, "secondary_window": NSNull()],
                                    api: true, fetchedAt: now)!
        precondition(!pro.hasShort && pro.week.percent == 0 && pro.week.resetsAt == reset)
        precondition(pro.staleReason == nil)
        precondition(pro.week.windowSeconds == 604_800)
        let dayThree = now.addingTimeInterval(3 * 86_400)
        let expected = 100.0 * 3 / 7
        let elapsed = pro.week.elapsedPercent(at: dayThree, fallbackDuration: nil)!
        precondition(abs(elapsed - expected) < 0.001)
        precondition(pro.week.elapsedPercent(at: now, fallbackDuration: nil) == 0)
        precondition(pro.week.elapsedPercent(at: reset, fallbackDuration: nil) == nil)
        precondition(pro.week.elapsedPercent(at: now.addingTimeInterval(-60), fallbackDuration: nil) == nil)

        // Normal two-window responses and reversed positions use the same mapping.
        for windows in [["primary_window": short, "secondary_window": weekly],
                        ["primary_window": weekly, "secondary_window": short]] {
            let u = CodexSource.usage(from: windows, api: true, fetchedAt: now)!
            precondition(u.fiveHour.percent == 23 && u.week.percent == 0)
            precondition(u.fiveHour.resetsAt == now.addingTimeInterval(3_600))
        }

        // Logs express durations in minutes, and must preserve event time / staleness.
        let logs = CodexSource.usage(from: ["primary": ["used_percent": 7, "window_minutes": 10_080,
                                                        "resets_at": reset.timeIntervalSince1970]],
                                     api: false, fetchedAt: now)!
        precondition(!logs.hasShort && logs.week.percent == 7 && logs.week.resetsAt == reset)
        precondition(logs.week.windowSeconds == 604_800)
        precondition(logs.fetchedAt == now && logs.staleReason == "from local logs")
        let bothLogs = CodexSource.usage(from: ["primary": ["used_percent": 3, "window_minutes": 300],
                                                "secondary": ["used_percent": 9, "window_minutes": 10_080]],
                                         api: false, fetchedAt: now)!
        precondition(bothLogs.fiveHour.percent == 3 && bothLogs.week.percent == 9)

        // Legacy records without duration metadata retain positional semantics.
        for api in [true, false] {
            let keys = api ? ["primary_window", "secondary_window"] : ["primary", "secondary"]
            let legacy = CodexSource.usage(from: [keys[0]: ["used_percent": 12], keys[1]: ["used_percent": 34]],
                                          api: api, fetchedAt: now)!
            precondition(legacy.fiveHour.percent == 12 && legacy.week.percent == 34)
        }
        precondition(CodexSource.usage(from: [:], api: true, fetchedAt: now) == nil)
        precondition(CodexSource.usage(from: ["primary_window": NSNull()], api: true, fetchedAt: now) == nil)

        let roundTrip = try JSONDecoder().decode(AgentUsage.self, from: JSONEncoder().encode(pro))
        precondition(roundTrip == pro && !roundTrip.hasShort)
        let oldData = try JSONDecoder().decode(Limit.self, from: Data(#"{"percent":40,"resetsAt":604800}"#.utf8))
        let oldDayThree = Date(timeIntervalSinceReferenceDate: 3 * 86_400)
        precondition(oldData.windowSeconds == nil)
        precondition(oldData.elapsedPercent(at: oldDayThree, fallbackDuration: nil) == nil)
        precondition(abs(oldData.elapsedPercent(at: oldDayThree, fallbackDuration: 604_800)! - expected) < 0.001)
        precondition(oldData.effectivePercent(at: oldData.resetsAt!) == 0)

        let day: TimeInterval = 86_400
        let monthEnd = Date(timeIntervalSince1970: 1_798_675_200)
        var month = AgentUsage(week: Limit(percent: 100, resetsAt: monthEnd), longLabel: "month")
        precondition(month.longFallbackIsEstimated && month.longFallbackDuration == 31 * day)
        let halfway = monthEnd.addingTimeInterval(-15.5 * day)
        precondition(month.week.elapsedPercent(at: halfway, fallbackDuration: month.longFallbackDuration) == 50)
        month.week.windowSeconds = 30 * day
        precondition(!month.longFallbackIsEstimated && month.longFallbackDuration == nil)
        precondition(month.week.elapsedPercent(at: monthEnd.addingTimeInterval(-15 * day), fallbackDuration: nil) == 50)
        print("Codex limit regression checks passed")
    }
}
