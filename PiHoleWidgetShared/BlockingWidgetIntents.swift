import AppIntents
import PiHoleKit
import WidgetKit

nonisolated struct BlockingServerEntity: AppEntity {
    let id: String
    let name: String
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Pi-hole Server" }
    static var defaultQuery: BlockingServerQuery { BlockingServerQuery() }
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ server: ServerConfiguration) {
        id = server.id.uuidString
        name = server.name
    }
}

nonisolated struct BlockingServerQuery: EntityQuery {
    @MainActor func entities(for identifiers: [String]) async throws -> [BlockingServerEntity] {
        PiHoleWidgetRuntime.configurations.servers.filter { identifiers.contains($0.id.uuidString) }.map(BlockingServerEntity.init)
    }
    @MainActor func suggestedEntities() async throws -> [BlockingServerEntity] {
        PiHoleWidgetRuntime.configurations.servers.map(BlockingServerEntity.init)
    }
    @MainActor func defaultResult() async -> BlockingServerEntity? {
        PiHoleWidgetRuntime.store.server(id: nil).map(BlockingServerEntity.init)
    }
}

struct SelectBlockingServerIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Choose Pi-hole Server" }
    static var description: IntentDescription { "Choose the one server this widget controls." }
    @Parameter(title: "Server") var server: BlockingServerEntity?
}

struct SetPiHoleBlockingIntent: AppIntent {
    static var title: LocalizedStringResource { "Set Pi-hole Blocking" }
    static var description: IntentDescription { "Pause for the app's default duration or resume blocking on one server." }
    static var openAppWhenRun: Bool { false }
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Server Identifier") var serverID: String
    @Parameter(title: "Resume Blocking") var resume: Bool

    init() {}
    init(serverID: UUID, resume: Bool) {
        self.serverID = serverID.uuidString
        self.resume = resume
    }

    @MainActor func perform() async throws -> some IntentResult {
        defer { WidgetCenter.shared.reloadTimelines(ofKind: PiHoleShared.widgetKind) }
        guard let id = UUID(uuidString: serverID) else { throw PiHoleWidgetService.Failure.missingServer }
        try await PiHoleWidgetRuntime.service.perform(resume ? .resume : .pause, serverID: id)
        return .result()
    }
}
