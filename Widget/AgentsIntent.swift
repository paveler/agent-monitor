// "Edit Widget" for the limits widget: which agents this widget shows, in which order.
// Left empty, it follows the agents turned on in the menu bar app.
import AppIntents
import WidgetKit

struct AgentEntity: AppEntity {
    let id: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Agent"
    static var defaultQuery = AgentQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(Provider.name(id))") }
}

struct AgentQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [AgentEntity] {
        identifiers.filter { Provider.get($0) != nil }.map(AgentEntity.init)
    }
    func suggestedEntities() async throws -> [AgentEntity] { Provider.all.map { AgentEntity(id: $0.id) } }
}

struct LimitsConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Agent Limits"
    static var description = IntentDescription("Choose the agents this widget shows. Leave empty to follow the menu bar app.")

    @Parameter(title: "Agents")
    var agents: [AgentEntity]?

    init() {}
}

extension LimitsConfigIntent {
    /// Picked agents in order, or the menu's when none are picked. Each size shows as many as fit.
    func resolvedAgents(_ snapshot: Snapshot) -> [String] {
        var ids: [String] = []
        for a in agents ?? [] where !ids.contains(a.id) { ids.append(a.id) }
        return ids.isEmpty ? snapshot.enabled : ids
    }
}
