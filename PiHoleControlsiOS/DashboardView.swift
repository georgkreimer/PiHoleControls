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
    @State private var operation: Task<Void, Never>?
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
                                perform(.pause(seconds: seconds))
                            }
                        }
                        Divider()
                        Button("Until I Resume") { perform(.pause(seconds: nil)) }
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
                    Text(controller.isRefreshingSummary ? "Loading today's activity..." : "No activity available yet")
                        .foregroundStyle(.secondary)
                }
                if let error = controller.summaryError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Today's activity")
            } footer: {
                if let date = controller.summaryUpdatedAt {
                    Text("Updated \(date, style: .relative) ago")
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await refresh() }
        .task(id: scenePhase) {
            guard scenePhase == .active, let token, !token.isEmpty else { return }
            if !configured {
                controller.configure(server: server, token: token)
                configured = true
            }
            // Wait for cancellation to finish without polling the main actor.
            await operation?.value
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { operation?.cancel() }
        }
        .onDisappear { operation?.cancel() }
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
        let seconds = PiHoleShared.validatedPause(pauseSeconds)
        let request = BlockingRequest.primaryAction(enabled: controller.isBlockingEnabled, pauseSeconds: seconds)
        return Button {
            if canConnect { perform(request) } else { onSettings() }
        } label: {
            Group {
                if !canConnect {
                    Label("Open Settings", systemImage: "gearshape")
                } else {
                    switch request {
                    case .resume: Label("Resume blocking", systemImage: "play.fill")
                    case .pause: Label("Pause for \(seconds / 60) minutes", systemImage: "pause.fill")
                    case .status: Label("Retry connection", systemImage: "arrow.clockwise")
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityIdentifier("blocking-primary-action")
        .disabled(canConnect && !canAct)
    }

    private func refresh() async {
        guard let status = perform(.status) else { return }
        await status.value
        guard !status.isCancelled, scenePhase == .active else { return }
        await controller.refreshSummary()
    }

    @discardableResult
    private func perform(_ request: BlockingRequest) -> Task<Void, Never>? {
        guard canAct else { return nil }
        operation = Task { @MainActor in
            defer { operation = nil }
            await controller.perform(request)
            guard !Task.isCancelled else { return }
            recordRefresh(request)
        }
        return operation
    }

    private func recordRefresh(_ request: BlockingRequest) {
        let store = PiHoleWidgetRuntime.store
        let previous = store.status(for: server)
        let status: PiHoleWidgetStatus
        if let enabled = controller.isBlockingEnabled {
            status = store.record(request, enabled: enabled, server: server, at: .now)
        } else {
            status = store.recordFailure(server, issue: .unreachable)
        }
        if previous?.isBlockingEnabled != status.isBlockingEnabled || previous?.issue != status.issue
            || previous?.pauseDeadline != status.pauseDeadline {
            WidgetCenter.shared.reloadTimelines(ofKind: PiHoleShared.widgetKind)
        }
    }
}
