// WidgetKit widgets: usage limits and "waiting on you".
import SwiftUI
import WidgetKit

/// One entry per minute so countdowns and "waiting for" ages tick. Fresh data is pushed by the app.
private func minuteEntries(_ make: (Date) -> Entry) -> Timeline<Entry> {
    let now = Date()
    let entries = (0..<15).map { make(now.addingTimeInterval(Double($0) * 60)) }
    return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
}

private func liveEntry(_ date: Date) -> Entry {
    let snap = SharedStore.load() ?? Snapshot()
    return Entry(date: date, snapshot: snap,
                 waiting: SessionStore.visible(SessionStore.loadWaiting(), now: date),
                 agents: snap.enabled)
}

extension AgentSession {
    static let demo: [AgentSession] = [
        AgentSession(agent: "claude", sessionId: "1", cwd: "/agent-monitor", title: "Fix the flaky test", state: .approval,
                     detail: "Bash: npm test", since: Date().addingTimeInterval(-180), updated: Date()),
        AgentSession(agent: "codex", sessionId: "2", cwd: "/1cable", title: "Refactor the parser", state: .yourTurn,
                     detail: "Refactored the parser", since: Date().addingTimeInterval(-720), updated: Date()),
    ]
}

/// "Agent Limits": the agents turned on in the menu. Must stay a StaticConfiguration: widgets already
/// on people's desktops were created without an intent, and WidgetKit can't migrate them to one.
struct LimitsProvider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snapshot: .placeholder, waiting: AgentSession.demo) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : liveEntry(Date()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(minuteEntries(liveEntry))
    }
}

/// "Agent Limits (Custom)": the agents picked in Edit Widget.
struct CustomLimitsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), snapshot: .placeholder, waiting: AgentSession.demo) }

    private func entry(_ date: Date, _ config: LimitsConfigIntent) -> Entry {
        var e = liveEntry(date)
        e.agents = config.resolvedAgents(e.snapshot)
        return e
    }
    func snapshot(for config: LimitsConfigIntent, in context: Context) async -> Entry {
        if context.isPreview {
            var e = placeholder(in: context)
            e.agents = config.agents?.isEmpty == false ? config.resolvedAgents(e.snapshot) : e.agents
            return e
        }
        return entry(Date(), config)
    }
    func timeline(for config: LimitsConfigIntent, in context: Context) async -> Timeline<Entry> {
        minuteEntries { entry($0, config) }
    }
}

struct WaitingProvider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), waiting: AgentSession.demo) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : liveEntry(Date()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(minuteEntries(liveEntry))
    }
}

/// macOS 27 offers extra large on the desktop in two shapes; older systems only the wide one.
private var limitsFamilies: [WidgetFamily] {
    if #available(macOS 27.0, *) { return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .systemExtraLargePortrait] }
    return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
}

struct AgentMonitorWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AgentMonitorWidget", provider: LimitsProvider()) { entry in
            AgentWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Agent Limits")
        .description("Usage limits for the agents turned on in the menu bar app. Large sizes also list agents waiting on you.")
        .supportedFamilies(limitsFamilies)
    }
}

struct CustomLimitsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "AgentLimitsCustom", intent: LimitsConfigIntent.self, provider: CustomLimitsProvider()) { entry in
            AgentWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Agent Limits (Custom)")
        .description("Usage limits for the agents you pick: right-click → Edit Widget. Large sizes also list agents waiting on you.")
        .supportedFamilies(limitsFamilies)
    }
}

struct WaitingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WaitingWidget", provider: WaitingProvider()) { entry in
            WaitingWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Waiting on You")
        .description("Claude Code and Codex sessions that need approval, an answer, or your next prompt.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct AgentMonitorWidgets: WidgetBundle {
    var body: some Widget {
        AgentMonitorWidget()
        CustomLimitsWidget()
        WaitingWidget()
    }
}
