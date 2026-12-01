import SwiftUI
import WidgetKit
import PiHoleKit

struct BlockingEntry: TimelineEntry {
    let date: Date
    let status: PiHoleWidgetStatus?
    let pauseSeconds: Int
}

struct BlockingTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> BlockingEntry {
        BlockingEntry(date: .now, status: PiHoleWidgetStatus(
            server: ServerConfiguration(name: "Home Pi-hole", host: "https://pihole.example.ts.net"),
            isBlockingEnabled: true, updatedAt: .now), pauseSeconds: 300)
    }

    func snapshot(for configuration: SelectBlockingServerIntent, in context: Context) async -> BlockingEntry {
        if context.isPreview { return placeholder(in: context) }
        return await entry(for: configuration)
    }

    func timeline(for configuration: SelectBlockingServerIntent, in context: Context) async -> Timeline<BlockingEntry> {
        let value = await entry(for: configuration)
        var entries = [value]
        if let updatedAt = value.status?.updatedAt {
            let expiry = updatedAt.addingTimeInterval(20 * 60)
            if expiry > value.date {
                // A local expiry entry also works when WidgetKit delays network refresh.
                entries.append(BlockingEntry(date: expiry, status: value.status, pauseSeconds: value.pauseSeconds))
            }
        }
        return Timeline(entries: entries, policy: .after(Date().addingTimeInterval(15 * 60)))
    }

    @MainActor private func entry(for configuration: SelectBlockingServerIntent) async -> BlockingEntry {
        #if PIHOLE_WIDGET_HOST_REVIEW && DEBUG && targetEnvironment(simulator)
        // Opt-in visual-review builds never contact a server or read credentials.
        return BlockingEntry(date: .now, status: PiHoleWidgetStatus(
            server: ServerConfiguration(name: "pihole.fixture.test", host: "https://pihole.fixture.test"),
            isBlockingEnabled: true, updatedAt: .now.addingTimeInterval(-16)), pauseSeconds: 300)
        #else
        // Invalid/deleted explicit identifiers never fall back to a different server.
        if let selected = configuration.server, UUID(uuidString: selected.id) == nil {
            return BlockingEntry(date: .now, status: nil, pauseSeconds: PiHoleWidgetRuntime.store.defaultPauseSeconds)
        }
        let id = configuration.server.flatMap { UUID(uuidString: $0.id) }
        let status = await PiHoleWidgetRuntime.service.refresh(serverID: id)
        return BlockingEntry(date: .now, status: status, pauseSeconds: PiHoleWidgetRuntime.store.defaultPauseSeconds)
        #endif
    }
}

@main
struct PiHoleBlockingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: PiHoleShared.widgetKind, intent: SelectBlockingServerIntent.self,
                               provider: BlockingTimelineProvider()) { entry in
            WidgetLayout(entry: entry)
        }
        .configurationDisplayName("Pi-hole Controls")
        .description("Pause blocking for your default time or resume it on one server.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct WidgetLayout: View {
    let entry: BlockingEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        BlockingWidgetView(status: entry.status, pauseSeconds: entry.pauseSeconds,
                           medium: family == .systemMedium, referenceDate: entry.date)
    }
}
