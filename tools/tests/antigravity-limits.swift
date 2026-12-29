// Run: swiftc Shared/Model.swift App/Sources.swift tools/tests/antigravity-limits.swift -o /tmp/antigravity-limits-test && /tmp/antigravity-limits-test
import Foundation

@main
enum AntigravityLimitsTests {
    static func parse(_ buckets: String) throws -> AgentUsage? {
        let json = #"{"command":{"name":"usage","data":{"groups":[\#(buckets)]}}}"#
        let j = try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        return AntigravitySource.usage(from: j, fetchedAt: Date(timeIntervalSince1970: 0))
    }

    static func main() throws {
        // Shape of agy 1.6.5. The Claude/GPT pool must not leak into the Gemini numbers, whatever the order.
        let other = #"{"buckets":[{"id":"3p-weekly","remaining_fraction":0.5},{"id":"3p-5h","remaining_fraction":0.5}]}"#
        let gemini = #"{"buckets":[{"id":"gemini-weekly","remaining_fraction":0.25,"reset_time":"2027-01-04T15:28:24Z"},{"id":"gemini-5h","remaining_fraction":1}]}"#
        for groups in ["\(gemini),\(other)", "\(other),\(gemini)"] {
            let u = try parse(groups)!
            precondition(u.week.percent == 75 && u.week.windowSeconds == 604_800)
            precondition(u.week.resetsAt == Date(timeIntervalSince1970: 1_799_076_504))
            precondition(u.fiveHour.percent == 0 && u.fiveHour.resetsAt == nil)
        }

        // Used up, weekly only: no 5h bar.
        let spent = try parse(#"{"buckets":[{"id":"gemini-weekly","remaining_fraction":0}]}"#)!
        precondition(spent.week.percent == 100 && !spent.hasShort)

        // agy omits a zero fraction; the reset time still tells the window is running.
        let omitted = try parse(#"{"buckets":[{"id":"gemini-weekly","reset_time":"2027-01-04T15:28:24Z"}]}"#)!
        precondition(omitted.week.percent == 100)

        // Nothing usable is an error, not 0%.
        let otherOnly = try parse(other)
        precondition(otherOnly == nil)
        let empty = try parse(#"{"buckets":[{"id":"gemini-weekly"}]}"#)
        precondition(empty == nil)
        precondition(AntigravitySource.usage(from: [:], fetchedAt: Date()) == nil)
        print("Antigravity limits: OK")
    }
}
