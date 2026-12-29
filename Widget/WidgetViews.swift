// SwiftUI views for the widget. Also used by tools/previews to render README images.
import AppIntents
import SwiftUI
import WidgetKit

struct Entry: TimelineEntry {
    let date: Date
    var snapshot = Snapshot()
    var waiting: [AgentSession] = []
    var agents: [String] = ["claude", "codex"]   // which agents the limits widget shows, in order
}

// MARK: - Views

enum Palette {
    static func tint(_ id: String) -> Color {
        guard let c = Provider.get(id)?.rgb else { return .secondary }
        return Color(red: c.0, green: c.1, blue: c.2)
    }
    static let ahead = Color(red: 0.96, green: 0.60, blue: 0.18)
    static let exhausted = Color(red: 1, green: 0.33, blue: 0.3)
}

func pctText(_ p: Double?) -> String { p.map { "\(Int($0.rounded()))%" } ?? "—" }

struct LimitMeter: View {
    let limit: Limit
    let label: String
    let tint: Color
    let now: Date
    let fallbackDuration: TimeInterval?
    var estimated = false
    var compact = false
    var showsInlineTime = true

    var body: some View {
        let used = limit.effectivePercent(at: now).flatMap { $0.isFinite ? $0 : nil }
        let elapsed = limit.elapsedPercent(at: now, fallbackDuration: fallbackDuration)
        let elapsedText = (estimated ? "≈" : "") + pctText(elapsed)
        let countdown = remaining(limit.resetsAt, now: now)
        let color = fillColor(used: used, elapsed: elapsed)
        VStack(spacing: compact ? 2 : 3) {
            HStack(spacing: 3) {
                Text(label)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                if compact, showsInlineTime {
                    if elapsed != nil {
                        HStack(spacing: 2) {
                            Image(systemName: "clock")
                                .font(.system(size: 7))
                            Text(elapsedText)
                        }
                        .fixedSize()
                        .foregroundStyle(.secondary)
                    }
                    if limit.resetsAt != nil {
                        Text(countdown)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 2)
                    }
                }
                Spacer(minLength: 0)
                Text(pctText(used))
                    .fontWeight(.semibold)
                    .fixedSize()
            }
            .font(.system(size: compact ? 9 : 11))
            .monospacedDigit()
            .lineLimit(1)

            GeometryReader { geometry in
                let fill = min(100, max(0, used ?? 0)) / 100
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.10))
                    Capsule().fill(color)
                        .frame(width: geometry.size.width * fill)
                }
                .frame(height: compact ? 4 : 6)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .leading) {
                    if let elapsed {
                        VStack(spacing: 2) {
                            Capsule().fill(.primary)
                            if estimated { Capsule().fill(.primary) }
                        }
                        .frame(width: 2, height: compact ? 8 : 10)
                        .offset(x: (geometry.size.width - 2) * elapsed / 100)
                    }
                }
            }
            .frame(height: compact ? 8 : 10)

            if !compact {
                HStack(spacing: 3) {
                    if elapsed != nil {
                        Image(systemName: "clock")
                            .font(.system(size: 8, weight: .medium))
                        Text(elapsedText).fixedSize()
                    }
                    Spacer(minLength: 0)
                    Text(countdown)
                }
                .font(.system(size: 9))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(accessibilityValue(used: used, elapsed: elapsed, countdown: countdown))
    }

    private func fillColor(used: Double?, elapsed: Double?) -> Color {
        guard let used else { return tint }
        if used >= 100 { return Palette.exhausted }
        if let elapsed, used - elapsed >= 5 { return Palette.ahead }
        return tint
    }

    private func accessibilityValue(used: Double?, elapsed: Double?, countdown: String) -> String {
        var parts = [used.map { "\(pctText($0)) used" } ?? "Usage unavailable"]
        parts.append(elapsed.map { (estimated ? "About " : "") + "\(pctText($0)) of window elapsed" }
                     ?? "Elapsed time unavailable")
        if limit.resetsAt != nil {
            parts.append(countdown == "reset" ? "Window reset" : "Resets in \(countdown)")
        }
        return parts.joined(separator: ", ")
    }
}

struct AgentHeader: View {
    let name: String
    let tint: Color
    var note: String? = nil   // e.g. "as of 16:15" when showing last known numbers
    var stale = false         // no room for the note: a hollow dot says "not live"
    var body: some View {
        HStack(spacing: 6) {
            Group {
                if stale { Circle().strokeBorder(tint, lineWidth: 1.5) } else { Circle().fill(tint) }
            }
            .frame(width: 7, height: 7)
            Text(name)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(name.count > 10 ? 0.75 : 1)
                .layoutPriority(1)
            if let note {
                Text(note).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(minHeight: 16)   // a name scaled down to fit keeps its column aligned
    }
}

struct MediumView: View {
    let entry: Entry
    var roomy = false

    func column(_ id: String, compact: Bool) -> some View {
        let u = entry.snapshot[id], tint = Palette.tint(id)
        return VStack(alignment: .leading, spacing: 7) {
            AgentHeader(name: entry.snapshot.agentName(id), tint: tint, note: compact ? nil : u.staleNote,
                        stale: compact && u.staleNote != nil)
            if let e = u.error {
                Text(e).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            } else {
                if u.hasShort {
                    LimitMeter(limit: u.fiveHour, label: "5h", tint: tint, now: entry.date,
                               fallbackDuration: 5 * 3600)
                }
                LimitMeter(limit: u.week, label: u.longName, tint: tint, now: entry.date,
                           fallbackDuration: u.longFallbackDuration, estimated: u.longFallbackIsEstimated)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        let ids = Array(entry.agents.prefix(roomy ? 6 : 3))
        let compact = ids.count > (roomy ? 4 : 2)
        let spacing: CGFloat = compact ? 8 : 14
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                if !ids.isEmpty {
                    Capsule().fill(.secondary).frame(width: 12, height: 4)
                        .accessibilityHidden(true)
                    Text("Used")
                    Capsule().fill(.primary).frame(width: 2, height: 9)
                        .padding(.leading, 6)
                        .accessibilityHidden(true)
                    Text("Time elapsed")
                }
                Spacer(minLength: 0)
                UpdatedBadge(updated: entry.snapshot.updated, now: entry.date)
            }
            .font(.system(size: 9, weight: .medium))
            .foregroundStyle(.secondary)
            if ids.isEmpty {
                NoAgents()
            } else {
                GeometryReader { geometry in
                    let separators = CGFloat(ids.count - 1)
                    let columnWidth = max(0, (geometry.size.width - separators * (1 + 2 * spacing)) / CGFloat(ids.count))
                    HStack(alignment: .top, spacing: spacing) {
                        ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                            if index > 0 { Rectangle().fill(.primary.opacity(0.1)).frame(width: 1) }
                            column(id, compact: compact).frame(width: columnWidth)
                        }
                    }
                }
            }
        }
    }
}

struct NoAgents: View {
    var body: some View {
        Text("No agents turned on. Pick them in the Agent Monitor menu or in Edit Widget.")
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// "3m ago ⟳": how old the numbers are, and a button that fetches fresh ones and redraws the widget.
struct UpdatedBadge: View {
    let updated: Date?
    let now: Date
    var compact = false
    var body: some View {
        Button(intent: RefreshIntent()) {
            HStack(spacing: 3) {
                Text(updated.map { let a = ago($0, now: now); return compact || a == "now" ? a : "\(a) ago" } ?? "—")
                    .monospacedDigit()
                Image(systemName: "arrow.clockwise").font(.system(size: 8.5, weight: .bold))
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.vertical, 2)
            .padding(.leading, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SmallView: View {
    let entry: Entry

    func meter(_ label: String, _ limit: Limit, _ tint: Color, duration: TimeInterval?,
               estimated: Bool = false, showsInlineTime: Bool = true) -> some View {
        LimitMeter(limit: limit, label: label, tint: tint, now: entry.date,
                   fallbackDuration: duration, estimated: estimated, compact: true, showsInlineTime: showsInlineTime)
    }

    func block(_ id: String, compact: Bool, showRefresh: Bool) -> some View {
        let u = entry.snapshot[id], tint = Palette.tint(id)
        return VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            HStack(spacing: 4) {
                AgentHeader(name: entry.snapshot.agentName(id), tint: tint, note: compact || showRefresh ? nil : u.staleNote,
                            stale: (compact || showRefresh) && u.staleNote != nil)
                if showRefresh {
                    Spacer(minLength: 0)
                    UpdatedBadge(updated: entry.snapshot.updated, now: entry.date, compact: u.sharedCursorGrok == true)
                        .fixedSize()
                }
            }
            if let e = u.error {
                Text(e).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(compact ? 1 : 2)
            } else if compact {
                HStack(alignment: .top, spacing: 8) {
                    if u.hasShort { meter("5h", u.fiveHour, tint, duration: 5 * 3600, showsInlineTime: false) }
                    let label = u.longName == "week" ? "wk" : u.longName == "month" ? "mo" : u.longName
                    meter(label, u.week, tint, duration: u.longFallbackDuration,
                          estimated: u.longFallbackIsEstimated, showsInlineTime: !u.hasShort)
                }
            } else {
                if u.hasShort { meter("5h", u.fiveHour, tint, duration: 5 * 3600) }
                meter(u.longName, u.week, tint, duration: u.longFallbackDuration,
                      estimated: u.longFallbackIsEstimated)
            }
        }
    }

    var body: some View {
        let ids = Array(entry.agents.prefix(3))
        VStack(alignment: .leading, spacing: ids.count > 2 ? 8 : 10) {
            if ids.isEmpty {
                UpdatedBadge(updated: entry.snapshot.updated, now: entry.date)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                NoAgents()
            }
            ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                block(id, compact: ids.count > 2, showRefresh: index == 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct AgentWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        switch family {
        case .systemSmall: SmallView(entry: entry)
        case .systemLarge: LargeView(entry: entry)
        case .systemExtraLarge: ExtraLargeView(entry: entry)
        default:
            if #available(macOS 27.0, *), family == .systemExtraLargePortrait { LargeView(entry: entry) }
            else { MediumView(entry: entry) }
        }
    }
}

/// Large limits widget: usage meters above the waiting list.
struct LargeView: View {
    let entry: Entry
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            MediumView(entry: entry).frame(height: 128)
            Rectangle().fill(.primary.opacity(0.1)).frame(height: 1)
            WaitingList(sessions: entry.waiting, now: entry.date, max: 4)
        }
    }
}

/// Extra large: usage meters for every agent and a two-column waiting list.
struct ExtraLargeView: View {
    let entry: Entry
    var body: some View {
        let list = entry.waiting
        VStack(alignment: .leading, spacing: 14) {
            MediumView(entry: entry, roomy: true).frame(height: 128)
            Rectangle().fill(.primary.opacity(0.1)).frame(height: 1)
            if list.count <= 4 {
                WaitingList(sessions: list, now: entry.date, max: 4)
            } else {
                HStack(alignment: .top, spacing: 24) {
                    WaitingList(sessions: Array(list.prefix(4)), now: entry.date, max: 4)
                    WaitingList(sessions: Array(list.dropFirst(4)), now: entry.date, max: 4)
                }
            }
        }
    }
}

// MARK: - Waiting on you

enum StateColor {
    static let blocking = Color(red: 1, green: 0.33, blue: 0.3)
    static func of(_ s: SessionState) -> Color { s.isBlocking ? blocking : .secondary }
}

struct WaitingRow: View {
    let s: AgentSession
    let now: Date
    var body: some View {
        Link(destination: s.openURL) {
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(Palette.tint(s.agent))
                    .frame(width: 7, height: 7)
                    .padding(.top, 5)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(s.displayTitle)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(s.displayTitle == s.project ? ago(s.since, now: now) : "\(s.project) · \(ago(s.since, now: now))")
                            .font(.system(size: 10, weight: .medium)).monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .layoutPriority(-1)
                    }
                    Text(s.detail.map { "\(s.state.label) · \($0)" } ?? s.state.label)
                        .font(.system(size: 10.5, weight: s.state.isBlocking ? .semibold : .regular))
                        .foregroundStyle(StateColor.of(s.state))
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct AllClear: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text("Nothing is waiting on you").foregroundStyle(.secondary)
        }
        .font(.system(size: 11, weight: .medium))
    }
}

struct WaitingList: View {
    let sessions: [AgentSession]
    let now: Date
    let max: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if sessions.isEmpty {
                AllClear()
            } else {
                ForEach(sessions.prefix(max)) { WaitingRow(s: $0, now: now) }
                if sessions.count > max {
                    Text("+\(sessions.count - max) more").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct WaitingHeader: View {
    let sessions: [AgentSession]
    var body: some View {
        let blocking = sessions.filter { $0.state.isBlocking }.count
        HStack(alignment: .firstTextBaseline) {
            Text("Waiting on you").font(.system(size: 13, weight: .semibold, design: .rounded))
            Spacer()
            if !sessions.isEmpty {
                Text("\(sessions.count)")
                    .font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(blocking > 0 ? StateColor.blocking : .secondary)
            }
        }
    }
}

struct WaitingSmallView: View {
    let entry: Entry
    var body: some View {
        let list = entry.waiting
        let blocking = list.filter { $0.state.isBlocking }.count
        VStack(alignment: .leading, spacing: 4) {
            Text("\(list.count)")
                .font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(blocking > 0 ? StateColor.blocking : (list.isEmpty ? .secondary : .primary))
            Text(list.isEmpty ? "all clear" : "waiting on you")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
            Spacer(minLength: 0)
            if let s = list.first {
                Text(s.displayTitle).font(.system(size: 11, weight: .semibold)).lineLimit(2)
                Text(s.state.label).font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(StateColor.of(s.state)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(list.first?.openURL)   // small widgets support only one tap target
    }
}

struct WaitingWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    var body: some View {
        switch family {
        case .systemSmall:
            WaitingSmallView(entry: entry)
        default:
            VStack(alignment: .leading, spacing: 10) {
                WaitingHeader(sessions: entry.waiting)
                WaitingList(sessions: entry.waiting, now: entry.date, max: family == .systemLarge ? 8 : 3)
            }
        }
    }
}
