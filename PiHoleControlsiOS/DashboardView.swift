import SwiftUI
import PiHoleKit
import WidgetKit

@MainActor
struct DashboardView: View {
    let server: ServerConfiguration
    let token: String?
    let onSettings: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var controller: PiHoleServerController
    @State private var configured = false
    @State private var lastRefreshed: Date?
    @State private var operation: Task<Void, Never>?
    @State private var operationID = UUID()
    @AppStorage(PiHoleShared.pauseDurationKey, store: PiHoleWidgetRuntime.defaults) private var pauseSeconds = 300

    init(server: ServerConfiguration, token: String?, onSettings: @escaping () -> Void,
         controller: PiHoleServerController? = nil) {
        self.server = server
        self.token = token
        self.onSettings = onSettings
        _controller = State(initialValue: controller ?? PiHoleServerController())
    }

    private var canConnect: Bool { !(token ?? "").isEmpty }
    private var canAct: Bool { configured && scenePhase == .active && !controller.isBusy && operation == nil }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: statusSymbol)
                            .font(.system(size: 30, weight: .medium))
                            .foregroundStyle(statusColor)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(statusTitle).font(.title2.bold())
                                .accessibilityIdentifier("blocking-status")
                            Text(server.host).font(.subheadline).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 0)
                        if controller.isBusy { ProgressView().accessibilityLabel("Updating server") }
                    }

                    primaryAction

                    if controller.isBlockingEnabled == false {
                        if let deadline = controller.disableDeadline {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                if deadline > context.date {
                                    HStack {
                                        Text("Pause remaining")
                                        Spacer()
                                        Text(deadline, style: .timer).monospacedDigit()
                                    }
                                    .font(.subheadline.weight(.medium)).foregroundStyle(.orange)
                                } else {
                                    Text("Checking whether the pause has ended...")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Text("No pause timer is available from this device.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }

                    Menu {
                        ForEach(PiHoleShared.pauseDurations, id: \.self) { seconds in
                            Button("\(seconds / 60) Minutes") {
                                perform { await controller.disable(seconds: seconds) }
                            }
                        }
                        Divider()
                        Button("Until I Resume") { perform { await controller.disable(seconds: nil) } }
                    } label: {
                        Label("Other pause durations", systemImage: "clock")
                            .font(.subheadline).frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .disabled(!canAct || controller.isBlockingEnabled == nil)
                }
                .padding(.vertical, 8)
            } footer: {
                Text("Controls only \(server.name). Pi-hole manages timed pauses.")
            }

            if !canConnect {
                Section {
                    Label("Credential unavailable", systemImage: "key.fill")
                    Text("Edit this server in Settings to restore its credential.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if let error = controller.errorMessage {
                Section("Connection") {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }

            Section {
                if let summary = controller.summary {
                    statistic("Queries", value: summary.queriesToday.formatted(), symbol: "arrow.left.arrow.right", color: .secondary)
                    statistic("Blocked", value: summary.blockedToday.formatted(), symbol: "hand.raised.fill", color: .secondary)
                    statistic("Block rate", value: summary.blockPercentage.formatted(.number.precision(.fractionLength(1))) + "%",
                              symbol: "chart.pie.fill", color: .secondary)
                } else {
                    Text(controller.isBusy ? "Loading today's activity..." : "No activity available yet")
                        .foregroundStyle(.secondary)
                }
                if let error = controller.summaryError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Today's activity")
            } footer: {
                if let lastRefreshed {
                    HStack(spacing: 4) {
                        Text("Updated")
                        Text(lastRefreshed, style: .relative)
                        Text("ago")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            guard canAct else { return }
            perform { await controller.refresh() }
            let refreshTask = operation
            await withTaskCancellationHandler {
                await refreshTask?.value
            } onCancel: {
                refreshTask?.cancel()
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active, let token, !token.isEmpty else { return }
            if !configured {
                controller.configure(server: server, token: token)
                configured = true
            }
            // A cancelled background request may still be releasing the controller.
            while controller.isBusy {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await controller.refresh()
            recordRefresh()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard !Task.isCancelled else { return }
                if operation == nil {
                    await controller.refresh()
                    recordRefresh()
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancelOperation() }
        }
        .onDisappear { cancelOperation() }
    }

    private func statistic(_ title: String, value: String, symbol: String, color: Color) -> some View {
        HStack {
            Label(title, systemImage: symbol).foregroundStyle(color)
            Spacer(minLength: 16)
            Text(value).font(.headline).monospacedDigit().foregroundStyle(.primary)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private var statusTitle: String {
        controller.isBlockingEnabled == nil && controller.isBusy
            ? "Connecting..." : BlockingState(enabled: controller.isBlockingEnabled).title
    }

    private var statusSymbol: String {
        switch controller.isBlockingEnabled {
        case true: "checkmark.shield.fill"
        case false: "pause.circle.fill"
        case nil: "shield.lefthalf.filled"
        }
    }

    private var statusColor: Color {
        switch controller.isBlockingEnabled {
        case true: .green
        case false: .orange
        case nil: .secondary
        }
    }

    private var primaryAction: some View {
        Button {
            if !canConnect { onSettings() }
            else if controller.isBlockingEnabled == false { perform { await controller.enable() } }
            else if controller.isBlockingEnabled == true {
                let seconds = PiHoleShared.pauseDurations.contains(pauseSeconds) ? pauseSeconds : 300
                perform { await controller.disable(seconds: seconds) }
            } else { perform { await controller.refresh() } }
        } label: {
            Label(primaryActionTitle, systemImage: primaryActionSymbol)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("blocking-primary-action")
        .disabled(canConnect && !canAct)
    }

    private var primaryActionTitle: String {
        if !canConnect { return "Open Settings" }
        if controller.isBlockingEnabled == false { return "Resume blocking" }
        if controller.isBlockingEnabled == true { return "Pause for \(PiHoleWidgetRuntime.store.defaultPauseSeconds / 60) minutes" }
        return "Retry connection"
    }

    private var primaryActionSymbol: String {
        if !canConnect { return "gearshape" }
        switch controller.isBlockingEnabled {
        case true: return "pause.fill"
        case false: return "play.fill"
        case nil: return "arrow.clockwise"
        }
    }

    private func perform(_ action: @escaping @MainActor () async -> Void) {
        guard canAct else { return }
        let id = UUID()
        operationID = id
        operation = Task { @MainActor in
            await action()
            guard operationID == id else { return }
            recordRefresh()
            operation = nil
        }
    }

    private func cancelOperation() {
        operationID = UUID()
        operation?.cancel()
        operation = nil
    }

    private func recordRefresh() {
        guard !Task.isCancelled, controller.errorMessage == nil, controller.isBlockingEnabled != nil else { return }
        lastRefreshed = .now
        let previous = PiHoleWidgetRuntime.store.status(for: server)
        PiHoleWidgetRuntime.store.save(PiHoleWidgetStatus(server: server,
            isBlockingEnabled: controller.isBlockingEnabled, updatedAt: lastRefreshed))
        if previous?.isBlockingEnabled != controller.isBlockingEnabled || previous?.issue != nil {
            WidgetCenter.shared.reloadTimelines(ofKind: PiHoleShared.widgetKind)
        }
    }
}
