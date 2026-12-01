import SwiftUI
import AppIntents
import WidgetKit
import PiHoleKit
import UIKit

struct BlockingWidgetView: View {
    let status: PiHoleWidgetStatus?
    let pauseSeconds: Int
    var medium = false
    var referenceDate = Date.now
    @Environment(\.dynamicTypeSize) private var typeSize

    private var state: BlockingState { status?.state(at: max(referenceDate, .now)) ?? .unavailable }
    private var stateColor: Color {
        switch state {
        case .active: .green
        case .paused: .orange
        case .unavailable: .secondary
        }
    }

    var body: some View {
        Group {
            if medium {
                VStack(alignment: .leading, spacing: 0) {
                    identity
                    Spacer(minLength: 8)
                    HStack(alignment: .center, spacing: 12) {
                        statusHeading
                        Spacer(minLength: 0)
                        controls
                    }
                    Spacer(minLength: 8)
                    freshness
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    identity
                    Spacer(minLength: 0)
                    statusHeading
                    if !typeSize.isAccessibilitySize { freshness }
                    Spacer(minLength: 0)
                    controls
                }
            }
        }
        .foregroundStyle(.primary)
        // Widgets have fixed bounds; retain readable scaling without clipping actions.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .containerBackground(for: .widget) { Color(uiColor: .secondarySystemGroupedBackground) }
    }

    private var identity: some View {
        HStack(spacing: 6) {
            Image("PiHoleMark").resizable().scaledToFit().frame(width: 14, height: 18)
                .accessibilityHidden(true)
            Text(status?.server.name ?? "Pi-hole Controls")
                .font(.caption.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(.secondary)
    }

    private var statusHeading: some View {
        HStack(alignment: .center, spacing: 7) {
            Circle().fill(stateColor).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(state.title)
                .font(medium ? .title3.weight(.semibold) : .headline)
                .foregroundStyle(.primary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var freshness: some View {
        if let status {
            VStack(alignment: .leading, spacing: 2) {
                if state == .unavailable, let enabled = status.isBlockingEnabled {
                    Text(enabled ? "Last known: active" : "Last known: paused")
                }
                if let date = status.updatedAt {
                    // Standalone dynamic dates expand in WidgetKit. Keep the whole sentence together.
                    Text("Updated \(date, style: .relative) ago")
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("widget-updated")
                } else {
                    Text(status.issue == .credentialUnavailable ? "Open app to reconnect" : "No confirmed status")
                }
            }
            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        } else {
            Text("Open the app to choose a server.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var controls: some View {
        if let status {
            if state == .unavailable {
                // Cached state must not choose a mutation. Keep both actions explicit.
                HStack(spacing: 6) { recoveryActions(status) }
                        .buttonStyle(.plain).font(.caption)
                        .disabled(status.issue == .credentialUnavailable)
                        .fixedSize(horizontal: medium, vertical: false)
            } else {
                let resume = state == .paused
                Button(intent: SetPiHoleBlockingIntent(serverID: status.server.id, resume: resume)) {
                    Group {
                        if typeSize.isAccessibilitySize || medium {
                            Text(resume ? "Resume" : "Pause \(pauseSeconds / 60)m")
                        } else {
                            Label(resume ? "Resume" : "Pause \(pauseSeconds / 60)m",
                                  systemImage: resume ? "play.fill" : "pause.fill")
                        }
                    }
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(.tint)
                        .frame(maxWidth: medium ? nil : .infinity, minHeight: 36)
                        .padding(.horizontal, 12)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: medium, vertical: false)
                .accessibilityLabel(resume ? "Resume blocking" : "Pause blocking for \(pauseSeconds / 60) minutes")
                .accessibilityIdentifier(resume ? "widget-resume" : "widget-pause")
            }
        }
    }

    @ViewBuilder private func recoveryActions(_ status: PiHoleWidgetStatus) -> some View {
        Button(intent: SetPiHoleBlockingIntent(serverID: status.server.id, resume: false)) {
            Text("Pause \(pauseSeconds / 60)m").lineLimit(1)
                .frame(maxWidth: medium ? nil : .infinity, minHeight: 32)
                .padding(.horizontal, medium ? 10 : 0)
                .background(.quaternary, in: Capsule())
        }
        Button(intent: SetPiHoleBlockingIntent(serverID: status.server.id, resume: true)) {
            Text("Resume").frame(maxWidth: medium ? nil : .infinity, minHeight: 32)
                .padding(.horizontal, medium ? 10 : 0)
                .background(.quaternary, in: Capsule())
        }
        .disabled(status.issue == .credentialUnavailable)
    }
}
