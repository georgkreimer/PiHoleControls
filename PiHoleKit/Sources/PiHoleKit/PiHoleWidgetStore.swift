import Foundation

public enum PiHoleShared {
    public static let suiteName = "group.com.littleappventures.PiHoleControls"
    public static let widgetKind = "PiHoleBlockingWidget"
    public static let pauseDurationKey = "defaultPauseSeconds"
    public static let pauseDurations = [60, 300, 900, 1800, 3600]
}

public struct PiHoleWidgetStatus: Codable, Equatable, Sendable {
    public let server: ServerConfiguration
    public let isBlockingEnabled: Bool?
    public let updatedAt: Date?
    public let issue: Issue?

    public enum Issue: String, Codable, Sendable {
        case unreachable, credentialUnavailable
    }

    public init(server: ServerConfiguration, isBlockingEnabled: Bool?, updatedAt: Date?, issue: Issue? = nil) {
        self.server = server
        self.isBlockingEnabled = isBlockingEnabled
        self.updatedAt = updatedAt
        self.issue = issue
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
        get {
            let value = defaults.integer(forKey: PiHoleShared.pauseDurationKey)
            return PiHoleShared.pauseDurations.contains(value) ? value : 300
        }
        set {
            defaults.set(PiHoleShared.pauseDurations.contains(newValue) ? newValue : 300,
                         forKey: PiHoleShared.pauseDurationKey)
        }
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

    public func save(_ status: PiHoleWidgetStatus) {
        guard configurations.servers.contains(status.server),
              let data = try? JSONEncoder().encode(status) else { return }
        defaults.set(data, forKey: cacheKey(status.server.id))
    }

    public func removeStatus(for id: UUID) { defaults.removeObject(forKey: cacheKey(id)) }

    private func cacheKey(_ id: UUID) -> String { "widgetStatus-\(id.uuidString)" }
}
