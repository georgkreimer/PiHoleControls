import Foundation

public enum BlockingRequest: Equatable, Sendable {
    case status
    case resume
    case pause(seconds: Int?)

    public static func primaryAction(enabled: Bool?, pauseSeconds: Int?) -> Self {
        switch enabled {
        case true: .pause(seconds: pauseSeconds)
        case false: .resume
        case nil: .status
        }
    }

    /// The countdown is an estimate, never permission to send a resume.
    public func deadline(afterConfirmation enabled: Bool, at now: Date, previous: Date?) -> Date? {
        guard !enabled else { return nil }
        switch self {
        case .pause(let seconds): return seconds.map { now.addingTimeInterval(Double($0)) }
        case .status: return previous.flatMap { $0 > now ? $0 : nil }
        case .resume: return nil
        }
    }
}

public protocol PiHoleClientProtocol: Sendable {
    /// Returns only a server-confirmed state. A rejected or ambiguous write must throw.
    func blocking(_ request: BlockingRequest) async throws -> Bool
    func fetchSummary() async throws -> PiHoleSummary
}

extension PiHoleClient: PiHoleClientProtocol {}
