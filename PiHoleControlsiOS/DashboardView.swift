import SwiftUI
import PiHoleKit

struct DashboardView: View {
    let server: ServerConfiguration
    let token: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var controller = PiHoleServerController()
    @State private var configured = false
    @State private var lastRefreshed: Date?
    @State private var operation: Task<Void, Never>?
    @State private var operationID = UUID()

    private var canConnect: Bool { !(token ?? "").isEmpty }
    private var canAct: Bool { configured && scenePhase == .active && !controller.isBusy && operation == nil }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top) {
                        Image(systemName: statusSymbol)
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(statusColor)
                            .accessibilityHidden(true)
                        Spacer()
                        if controller.isBusy { ProgressView().accessibilityLabel("Updating server") }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(statusTitle).font(.title2.bold())
                        Text(server.host).font(.subheadline).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if controller.isBlockingEnabled == false {
                        if let deadline = controller.disableDeadline {
                            TimelineView(.periodic(from: .now, by: 1)) { context in
                                if deadline > context.date {
                                    HStack {
                                        Text("Pause remaining")
                                        Spacer()
                                        Text(deadline, style: .timer).monospacedDigit()
                                    }
                                    .font(.subheadline.weight(.medium)).foregroundStyle(.blue)
                                } else {
                                    Text("Pause elapsed. Waiting for Pi-hole status.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Text("Blocking is paused. No pause timer is available from this device.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .contain)
            }

            Section {
                if controller.isBlockingEnabled == false {
                    Button { perform { await controller.enable() } } label: {
                        Label("Resume Blocking", systemImage: "shield.checkered")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }
                    .buttonStyle(.borderedProminent).tint(.green)
                    .disabled(!canAct)
                }
                Menu {
                    Button("5 Minutes") { pause(minutes: 5) }
                    Button("30 Minutes") { pause(minutes: 30) }
                    Button("60 Minutes") { pause(minutes: 60) }
                    Divider()
                    Button("Until I Resume") { perform { await controller.disable(seconds: nil) } }
                } label: {
                    Label(controller.isBlockingEnabled == false ? "Change Pause Duration" : "Pause Blocking",
                          systemImage: "pause.circle")
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .disabled(!canAct || controller.isBlockingEnabled == nil)
            } footer: {
                Text("Controls affect only \(server.name). Pi-hole manages timed pauses; this app never automatically enables blocking.")
            }

            if !canConnect {
                Section {
                    Label("Credential unavailable", systemImage: "key.fill")
                    Text("Open Settings and edit this server to save its API token or app password again.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if let error = controller.errorMessage {
                Section("Connection") {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    Button("Try Again") { perform { await controller.refresh() } }.disabled(!canAct)
                }
            }

            Section {
                if let summary = controller.summary {
                    statistic("Queries", value: summary.queriesToday.formatted(), symbol: "arrow.left.arrow.right", color: .blue)
                    statistic("Blocked", value: summary.blockedToday.formatted(), symbol: "hand.raised.fill", color: .green)
                    statistic("Blocked Percentage", value: summary.blockPercentage.formatted(.number.precision(.fractionLength(1))) + "%",
                              symbol: "chart.pie.fill", color: .green)
                } else {
                    Text(controller.isBusy ? "Loading today's activity..." : "No activity available yet")
                        .foregroundStyle(.secondary)
                }
                if let error = controller.summaryError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Today's Activity")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let lastRefreshed {
                        Text("Status refreshed \(lastRefreshed.formatted(date: .omitted, time: .standard))")
                    } else {
                        Text("Not refreshed yet")
                    }
                    Text("Pull to refresh. Updates every 20 seconds while the app is active.")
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
        switch controller.isBlockingEnabled {
        case true: "Blocking Active"
        case false: "Blocking Paused"
        case nil: controller.isBusy ? "Connecting..." : "Status Unavailable"
        }
    }

    private var statusSymbol: String {
        switch controller.isBlockingEnabled {
        case true: "checkmark.shield.fill"
        case false: "pause.circle.fill"
        case nil: "shield.lefthalf.filled"
        }
    }

    private var statusColor: Color { controller.isBlockingEnabled == true ? .green : .blue }

    private func pause(minutes: Int) {
        perform { await controller.disable(seconds: minutes * 60) }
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
    }
}
