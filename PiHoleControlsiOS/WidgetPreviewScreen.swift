#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import PiHoleKit

struct WidgetPreviewScreen: View {
    @AppStorage(PiHoleShared.pauseDurationKey, store: PiHoleWidgetRuntime.defaults) private var pauseSeconds = 300
    @State private var showSettings = false

    private var status: PiHoleWidgetStatus? {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--widget-empty") { return nil }
        return PiHoleWidgetStatus(server: ServerConfiguration(name: "pihole.fixture.test", host: "https://pihole.fixture.test"),
            isBlockingEnabled: !arguments.contains("--widget-paused"), updatedAt: .now.addingTimeInterval(-60),
            issue: arguments.contains("--widget-stale") ? .unreachable : nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Small").font(.headline)
                    card(medium: false).frame(width: 170, height: 170)
                    Text("Medium").font(.headline)
                    card(medium: true).frame(height: 170)
                }.padding()
            }
            .navigationTitle("Widget Preview")
            .toolbar { Button("Settings") { showSettings = true } }
            .sheet(isPresented: $showSettings) {
                ServerSettingsView(servers: [], configurations: PiHoleWidgetRuntime.configurations,
                    onSaved: { _ in }, onDeleted: { _ in }, onPair: {})
            }
        }
        .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("--preview-dark") ? .dark : nil)
    }

    private func card(medium: Bool) -> some View {
        BlockingWidgetView(status: status, pauseSeconds: pauseSeconds, medium: medium)
            .padding(16)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 22))
    }
}
#endif
