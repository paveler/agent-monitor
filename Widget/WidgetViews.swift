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
    static func level(_ p: Double?, tint: Color) -> Color {
        guard let p else { return .secondary }
        if p >= 90 { return Color(red: 1, green: 0.33, blue: 0.3) }
        if p >= 75 { return Color(red: 1, green: 0.66, blue: 0.2) }
        return tint
    }
}

func pctText(_ p: Double?) -> String { p.map { "\(Int($0.rounded()))%" } ?? "—" }

struct Ring: View {
    let limit: Limit
    let label: String
    let tint: Color
    let now: Date
    var compact = false   // three agents side by side

    var body: some View {
        let p = limit.effectivePercent(at: now)
        let line: CGFloat = compact ? 5 : 6
        VStack(spacing: compact ? 5 : 6) {
            ZStack {
                Circle().stroke(.primary.opacity(0.1), lineWidth: line)
                Circle()
                    .trim(from: 0, to: CGFloat((p ?? 0) / 100))
                    .stroke(Palette.level(p, tint: tint), style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(pctText(p))
                    .font(.system(size: compact ? 12 : 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .frame(width: compact ? 42 : 54, height: compact ? 42 : 54)
            VStack(spacing: 1) {
                Text(label).font(.system(size: 11, weight: .semibold))
                Text(remaining(limit.resetsAt, now: now))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct AgentHeader: View {
    let name: String
    let tint: Color
    var note: String? = nil   // e.g. "as of 16:15" when showing last known numbers
    var stale = false         // no room for the note: a hollow dot says "not live"
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Group {
                if stale { Circle().strokeBorder(tint, lineWidth: 1.5) } else { Circle().fill(tint) }
            }
            .frame(width: 7, height: 7)
            Text(name).font(.system(size: 13, weight: .semibold, design: .rounded))
            if let note {
                Text(note).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct MediumView: View {
    let entry: Entry
    var roomy = false   // extra large: full-size rings even for three agents

    func column(_ id: String, compact: Bool) -> some View {
        let u = entry.snapshot[id], tint = Palette.tint(id)
        return VStack(alignment: .leading, spacing: 10) {
            AgentHeader(name: Provider.name(id), tint: tint, note: compact ? nil : u.staleNote,
                        stale: compact && u.staleNote != nil)
            if let e = u.error {
                Text(e).font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                HStack(spacing: compact ? 7 : 12) {
                    if u.hasShort {
                        Ring(limit: u.fiveHour, label: compact ? "5h" : "5 hours", tint: tint, now: entry.date, compact: compact)
                    }
                    Ring(limit: u.week, label: u.longName, tint: tint, now: entry.date, compact: compact)
                }
                .frame(maxWidth: .infinity, alignment: roomy ? .center : .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        let ids = Array(entry.agents.prefix(roomy ? 5 : 3))
        let compact = ids.count > (roomy ? 4 : 2)
        HStack(alignment: .top, spacing: compact ? 9 : 14) {
            if ids.isEmpty { NoAgents() }
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                if i > 0 { Rectangle().fill(.primary.opacity(0.1)).frame(width: 1) }
                column(id, compact: compact)
            }
        }
        .overlay(alignment: .topTrailing) { UpdatedBadge(updated: entry.snapshot.updated, now: entry.date) }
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
    var body: some View {
        Button(intent: RefreshIntent()) {
            HStack(spacing: 3) {
                Text(updated.map { let a = ago($0, now: now); return a == "now" ? "now" : "\(a) ago" } ?? "—")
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

    func bar(_ label: String, _ l: Limit, _ tint: Color) -> some View {
        let p = l.effectivePercent(at: entry.date)
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(pctText(p)).monospacedDigit().fontWeight(.semibold)
            }
            .font(.system(size: 10, weight: .medium))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.1))
                    Capsule().fill(Palette.level(p, tint: tint))
                        .frame(width: max(4, g.size.width * CGFloat((p ?? 0) / 100)))
                }
            }
            .frame(height: 5)
        }
    }

    func block(_ id: String, compact: Bool) -> some View {
        let u = entry.snapshot[id], tint = Palette.tint(id)
        return VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            AgentHeader(name: Provider.name(id), tint: tint, note: compact ? nil : u.staleNote,
                        stale: compact && u.staleNote != nil)
            if let e = u.error {
                Text(e).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(compact ? 1 : 2)
            } else if compact {
                // Three agents: both windows on one line, no countdowns.
                HStack(spacing: 8) {
                    if u.hasShort { bar("5h", u.fiveHour, tint) }
                    bar(u.longName == "week" ? "wk" : "mo", u.week, tint)
                }
            } else {
                if u.hasShort { bar("5h · " + remaining(u.fiveHour.resetsAt, now: entry.date), u.fiveHour, tint) }
                bar(u.longName + " · " + remaining(u.week.resetsAt, now: entry.date), u.week, tint)
            }
        }
    }

    var body: some View {
        let ids = Array(entry.agents.prefix(3))
        VStack(alignment: .leading, spacing: ids.count > 2 ? 8 : 10) {
            if ids.isEmpty { NoAgents() }
            ForEach(ids, id: \.self) { block($0, compact: ids.count > 2) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topTrailing) { UpdatedBadge(updated: entry.snapshot.updated, now: entry.date) }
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

/// Large limits widget: rings on top, who's waiting below.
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

/// Extra large (two large widths): full-size rings for every agent, the waiting list in two columns.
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
