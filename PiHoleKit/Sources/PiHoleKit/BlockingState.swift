import Foundation

public enum BlockingState: Equatable, Sendable {
    case active, paused, unavailable

    public init(enabled: Bool?) {
        switch enabled {
        case true: self = .active
        case false: self = .paused
        case nil: self = .unavailable
        }
    }

    public var title: String {
        switch self {
        case .active: "Blocking active"
        case .paused: "Blocking paused"
        case .unavailable: "Status unavailable"
        }
    }
}

extension PiHoleWidgetStatus {
    public func state(at date: Date) -> BlockingState {
        guard let expiresAt, date < expiresAt else { return .unavailable }
        return BlockingState(enabled: isBlockingEnabled)
    }
}
