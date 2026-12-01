import Foundation
import PiHoleKit

@MainActor
enum PiHoleWidgetRuntime {
    static let suiteName: String = {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            return "PiHoleControls.UITests.\(UUID())"
        }
        #endif
        return PiHoleShared.suiteName
    }()
    static let defaults = UserDefaults(suiteName: suiteName)!
    static let configurations = ServerConfigurationStore(suiteName: suiteName,
        keychainAccessGroup: Bundle.main.object(forInfoDictionaryKey: "PiHoleKeychainAccessGroup") as? String)
    static let store = PiHoleWidgetStore(defaults: defaults, configurations: configurations)
    static let service = PiHoleWidgetService(store: store, token: { configurations.retrieveToken(for: $0) })
}
