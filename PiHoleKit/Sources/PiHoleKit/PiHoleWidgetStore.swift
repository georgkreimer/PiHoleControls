import Foundation

public enum PiHoleShared {
    public static let suiteName = "group.com.littleappventures.PiHoleControls"
    public static let widgetKind = "PiHoleBlockingWidget"
    public static let pauseDurationKey = "defaultPauseSeconds"
    public static let pauseDurations = [60, 300, 900, 1800, 3600]

    public static func validatedPause(_ seconds: Int) -> Int {
        pauseDurations.contains(seconds) ? seconds : 300
    }
}

public struct PiHoleWidgetStatus: Codable, Equatable, Sendable {
    public let server: ServerConfiguration
    public let isBlockingEnabled: Bool?
    public let updatedAt: Date?
    public let issue: Issue?
    public let pauseDeadline: Date?

    public var expiresAt: Date? {
        guard issue == nil, let updatedAt else { return nil }
        let staleAt = updatedAt.addingTimeInterval(20 * 60)
        return min(pauseDeadline ?? staleAt, staleAt)
    }

    public enum Issue: String, Codable, Sendable {
        case unreachable, credentialUnavailable
    }

    public init(server: ServerConfiguration, isBlockingEnabled: Bool?, updatedAt: Date?,
                issue: Issue? = nil, pauseDeadline: Date? = nil) {
        self.server = server
        self.isBlockingEnabled = isBlockingEnabled
        self.updatedAt = updatedAt
        self.issue = issue
        self.pauseDeadline = isBlockingEnabled == false ? pauseDeadline : nil
    }
}

public final class PiHoleWidgetStore {
    private let defaults: UserDefaults
    public let configurations: ServerConfigurationStore

    public init(defaults: UserDefaults, configurations: ServerConfigurationStore) {
        self.defaults = defaults
        self.configurations = configurations
    }

    public var defaultPauseSeconds: Int {
        get { PiHoleShared.validatedPause(defaults.integer(forKey: PiHoleShared.pauseDurationKey)) }
        set { defaults.set(PiHoleShared.validatedPause(newValue), forKey: PiHoleShared.pauseDurationKey) }
    }

    public var preferredServerID: UUID? {
        get { defaults.string(forKey: "widgetServerID").flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: "widgetServerID") }
    }

    public func server(id: UUID?) -> ServerConfiguration? {
        let servers = configurations.servers
        // A deleted explicitly selected server must never silently target another.
        if let id { return servers.first { $0.id == id } }
        return servers.first { $0.id == preferredServerID } ?? servers.first
    }

    public func status(for server: ServerConfiguration) -> PiHoleWidgetStatus? {
        guard let data = defaults.data(forKey: cacheKey(server.id)),
              let cached = try? JSONDecoder().decode(PiHoleWidgetStatus.self, from: data),
              cached.server == server else { return nil }
        return cached
    }

    @discardableResult
    public func record(_ request: BlockingRequest, enabled: Bool, server: ServerConfiguration,
                       at date: Date) -> PiHoleWidgetStatus {
        let deadline = request.deadline(afterConfirmation: enabled, at: date,
                                        previous: status(for: server)?.pauseDeadline)
        let updated = PiHoleWidgetStatus(server: server, isBlockingEnabled: enabled, updatedAt: date,
                                         pauseDeadline: deadline)
        save(updated)
        return updated
    }

    @discardableResult
    public func recordFailure(_ server: ServerConfiguration, issue: PiHoleWidgetStatus.Issue) -> PiHoleWidgetStatus {
        let cached = status(for: server)
        let failed = PiHoleWidgetStatus(server: server, isBlockingEnabled: cached?.isBlockingEnabled,
                                        updatedAt: cached?.updatedAt, issue: issue, pauseDeadline: cached?.pauseDeadline)
        save(failed)
        return failed
    }

    public func save(_ status: PiHoleWidgetStatus) {
        guard configurations.servers.contains(status.server),
              let data = try? JSONEncoder().encode(status) else { return }
        defaults.set(data, forKey: cacheKey(status.server.id))
    }

    public func removeStatus(for id: UUID) { defaults.removeObject(forKey: cacheKey(id)) }

    private func cacheKey(_ id: UUID) -> String { "widgetStatus-\(id.uuidString)" }
}
