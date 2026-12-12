//
//  ContentView.swift
//  PiHoleControls
//
//  Created by Georg Kreimer on 11/25/25.
//

import SwiftUI
import AppKit
import ServiceManagement
import PiHoleKit

extension Animation {
    static let panelNavigation = Animation.easeOut(duration: 0.30)
    static let controlFeedback = Animation.easeOut(duration: 0.14)
}

// MARK: - Main Container View

@MainActor
struct ContentView: View {
    @EnvironmentObject var store: PiHoleStore
    @Environment(\.dismissMenu) private var dismissMenu
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSettings = false
    @State private var statusHeight: CGFloat = 0
    @State private var settingsHeight: CGFloat = 0

    private var containerHeight: CGFloat {
        let active = showSettings ? settingsHeight : statusHeight
        let available = max(300, (NSScreen.main?.visibleFrame.height ?? 800) - 80)
        return min(max(active, 1), available)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Status view
            StatusContentView(
                store: store,
                onSettingsTapped: { showSettings = true },
                onDisable: { dismissMenu?() }
            )
            .frame(width: 300)
            .fixedSize(horizontal: false, vertical: true)
            .background(HeightReader { statusHeight = $0 })
            .offset(x: showSettings && !reduceMotion ? -300 : 0)
            .opacity(showSettings ? 0 : 1)
            .disabled(showSettings)
            .accessibilityHidden(showSettings)

            // Settings view
            ScrollView {
                SettingsContentView(
                    store: store,
                    onBack: { showSettings = false }
                )
                .frame(width: 300)
                .fixedSize(horizontal: false, vertical: true)
                .background(HeightReader { settingsHeight = $0 })
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: 300, height: containerHeight)
            .offset(x: showSettings || reduceMotion ? 0 : 300)
            .opacity(showSettings ? 1 : 0)
            .allowsHitTesting(showSettings)
            .accessibilityHidden(!showSettings)
        }
        .frame(width: 300, height: containerHeight, alignment: .top)
        .background(.ultraThinMaterial)
        .clipped()
        .animation(reduceMotion ? nil : .panelNavigation, value: showSettings)
        .animation(reduceMotion ? nil : .panelNavigation, value: containerHeight)
        .background {
            Button("Refresh Status") { store.refreshStatus() }
                .keyboardShortcut("r", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - View Height Reader

struct HeightReader: View {
    var onChange: (CGFloat) -> Void

    var body: some View {
        GeometryReader { proxy in
            Color.clear
                .preference(key: ViewHeightKey.self, value: proxy.size.height)
        }
        .onPreferenceChange(ViewHeightKey.self, perform: onChange)
    }
}

private struct ViewHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// MARK: - Status Content View

private struct StatusContentView: View {
    @ObservedObject var store: PiHoleStore
    let onSettingsTapped: () -> Void
    let onDisable: () -> Void

    // Routine polling should not replace a confirmed state with a loading screen.
    private var isChecking: Bool { store.isLoading && store.isBlockingEnabled == nil }

    var body: some View {
        VStack(spacing: 0) {
            statusCard
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 14)

            actionSection
                .padding(.horizontal, 16)
                .padding(.bottom, 14)

            Divider()
                .opacity(0.5)

            footerButtons
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
    }


    // MARK: - Status Card

    private var statusCard: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(statusGlowGradient)
                    .frame(width: 80, height: 80)
                    .blur(radius: 20)
                    .opacity(0.6)

                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 64, height: 64)

                Circle()
                    .strokeBorder(statusBorderGradient, lineWidth: 2)
                    .frame(width: 64, height: 64)

                statusIcon
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(statusIconGradient)
            }

            VStack(spacing: 4) {
                Text(statusTitle)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)

                Group {
                    if let remaining = store.remainingDisableSeconds, remaining > 0 {
                        Text(formatTime(remaining))
                            .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(statusIconGradient)
                    } else if let error = store.lastError {
                        Text(error)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.red.opacity(0.9))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    } else {
                        Text(URLComponents(string: store.host)?.host ?? "Open Settings to connect")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                    }
                }
                .frame(height: 28)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.1), radius: 10, y: 5)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.2), lineWidth: 1)
        }
    }

    // MARK: - Action Section

    private var actionSection: some View {
        VStack(spacing: 10) {
            let request = store.primaryAction
            let label = actionLabel(request)
            ActionButton(
                title: label.title,
                icon: label.icon,
                style: store.isBlockingEnabled == true ? .destructive : .primary,
                isLoading: store.isLoading
            ) {
                guard request == store.primaryAction, store.perform(request) != nil else { return }
                if case .pause = request { onDisable() }
            }
            .keyboardShortcut(label.shortcut)
            .id(store.isBlockingEnabled)
            .transition(.opacity)

            HStack(spacing: 6) {
                ForEach(PiHoleStore.pauseMinutes, id: \.self) { minutes in
                    DurationPill(
                        label: minutes == 0 ? "∞" : "\(minutes)m",
                        isSelected: store.defaultDisableMinutes == minutes,
                        action: { store.defaultDisableMinutes = minutes }
                    )
                    .disabled(store.isBlockingEnabled != true)
                }
            }
            .opacity(store.isBlockingEnabled == true ? 1 : 0.4)
        }
        .animation(.controlFeedback, value: store.isBlockingEnabled)
    }

    private func actionLabel(_ request: BlockingRequest) -> (title: String, icon: String, shortcut: KeyboardShortcut?) {
        switch request {
        case .status: ("Refresh Status", "arrow.clockwise", nil)
        case .resume: ("Resume Blocking", "shield.fill", KeyboardShortcut("e", modifiers: .command))
        case .pause: ("Pause Blocking", "shield.slash.fill", KeyboardShortcut("d", modifiers: .command))
        }
    }

    // MARK: - Footer

    private var footerButtons: some View {
        HStack(spacing: 4) {
            FooterButton(title: "Settings", icon: "gearshape.fill", action: onSettingsTapped)
            Spacer()
            FooterButton(title: "Quit", icon: "power") {
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - Helpers

    private var statusIcon: Image {
        if isChecking {
            return Image(systemName: "arrow.trianglehead.2.counterclockwise.rotate.90")
        }
        guard let enabled = store.isBlockingEnabled else {
            return Image(systemName: "questionmark.circle.fill")
        }
        return Image(systemName: enabled ? "shield.fill" : "shield.slash.fill")
    }

    private var statusTitle: String {
        if isChecking { return "Checking status..." }
        return BlockingState(enabled: store.isBlockingEnabled).title
    }

    private var statusGlowGradient: RadialGradient {
        let color = statusColor
        return RadialGradient(
            colors: [color, color.opacity(0)],
            center: .center,
            startRadius: 0,
            endRadius: 50
        )
    }

    private var statusBorderGradient: LinearGradient {
        LinearGradient(
            colors: [.white.opacity(0.3), .white.opacity(0.1)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var statusIconGradient: LinearGradient {
        let color = statusColor
        return LinearGradient(
            colors: [color, color.opacity(0.7)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var statusColor: Color {
        if isChecking { return .blue }
        guard let enabled = store.isBlockingEnabled else { return .gray }
        return enabled ? .green : .orange
    }

    private func formatTime(_ seconds: Int) -> String {
        let min = seconds / 60
        let sec = seconds % 60
        return String(format: "%d:%02d", min, sec)
    }
}

// MARK: - Settings Content View

struct SettingsContentView: View {
    @ObservedObject var store: PiHoleStore
    var onBack: (() -> Void)? = nil
    @State var testResult: PiHoleStore.ConnectionTestResult?
    @State var isTesting = false
    @State private var showSelfSignedWarning = false
    @State private var showPairing = false
    @AppStorage("showDockIcon") private var showDockIcon = false
    @AppStorage("launchAtLogin") private var launchAtLogin = false

    var body: some View {
        Group {
            if showPairing {
                PairingView(store: store, host: store.host) {
                    showPairing = false
                }
            } else {
                settingsContent
            }
        }
    }

    private var settingsContent: some View {
        VStack(spacing: 0) {
            // Header
            settingsHeader
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 14)

            // Main content
            VStack(spacing: 12) {
                serverCard
                optionsCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)

            if let onBack {
                Divider().opacity(0.5)
                HStack {
                    FooterButton(title: "Back", icon: "chevron.left", action: onBack)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
        .onAppear {
            // Sync launch-at-login toggle with actual system state
            if !AppDelegate.isTesting {
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
        .onChange(of: store.host) { testResult = nil }
        .onChange(of: store.token) { testResult = nil }
        .onChange(of: store.allowSelfSignedCert) { testResult = nil }
        .alert("Security Warning", isPresented: $showSelfSignedWarning) {
            Button("Enable Anyway", role: .destructive) {
                store.allowSelfSignedCert = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Disabling certificate validation makes your connection vulnerable to man-in-the-middle attacks. Only enable this if you understand the risks and trust your network.")
        }
    }

    // MARK: - Header

    private var settingsHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.blue, .blue.opacity(0)],
                            center: .center,
                            startRadius: 0,
                            endRadius: 30
                        )
                    )
                    .frame(width: 50, height: 50)
                    .blur(radius: 12)
                    .opacity(0.5)

                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 44, height: 44)

                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.3), .white.opacity(0.1)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.5
                        )
                        .frame(width: 44, height: 44)

                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.blue, .blue.opacity(0.7)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Settings")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("Configure your Pi-hole")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.1), radius: 8, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.2), lineWidth: 1)
        }
    }

    // MARK: - Server Card (connection + test)

    private var serverCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Section header with test button
            HStack {
                sectionHeader(icon: "server.rack", color: .blue, title: "Server")
                Spacer()
                testButton
            }

            // Fields
            VStack(spacing: 10) {
                SettingsTextField(
                    icon: "globe",
                    placeholder: "Host or URL",
                    hint: "https://pi.hole or https://192.168.1.2:8080",
                    text: $store.host
                )

                SettingsSecureField(
                    icon: "key.fill",
                    placeholder: "API Token / Password",
                    text: $store.token
                )
            }

            HStack {
                PairingActions(isConfigured: store.isConfigured, onPair: { showPairing = true })
                Spacer()
                testFeedback
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .animation(.controlFeedback, value: isTesting)
            }

            // Keep the previous error's space during a retry, not on initial load.
            if case .failure(let message) = testResult {
                Label(String(message.prefix(80)), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(isTesting ? 0.5 : 1)
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.2), lineWidth: 1)
        }
    }

    // MARK: - Options Card (preferences)

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "slider.horizontal.3", color: .gray, title: "Options")

            VStack(spacing: 0) {
                // Self-signed certificates
                optionToggle(
                    icon: "lock.shield",
                    iconColor: store.allowSelfSignedCert ? .orange : .secondary,
                    label: "Self-signed certificates",
                    isOn: Binding(
                        get: { store.allowSelfSignedCert },
                        set: { newValue in
                            if newValue {
                                showSelfSignedWarning = true
                            } else {
                                store.allowSelfSignedCert = false
                            }
                        }
                    )
                )

                Divider().opacity(0.3).padding(.leading, 28)

                // Launch at login
                optionToggle(
                    icon: "sunrise",
                    iconColor: launchAtLogin ? .yellow : .secondary,
                    label: "Launch at login",
                    isOn: $launchAtLogin
                )
                .onChange(of: launchAtLogin) {
                    guard !AppDelegate.isTesting else { return }
                    do {
                        if launchAtLogin {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        launchAtLogin.toggle() // revert on failure
                    }
                }

                Divider().opacity(0.3).padding(.leading, 28)

                // Dock icon
                optionToggle(
                    icon: "dock.rectangle",
                    iconColor: .secondary,
                    label: "Show dock icon",
                    isOn: $showDockIcon
                )
                .onChange(of: showDockIcon) {
                    guard !AppDelegate.isTesting else { return }
                    NSApp.setActivationPolicy(showDockIcon ? .regular : .accessory)
                    if showDockIcon {
                        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    }
                }
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.2), lineWidth: 1)
        }
    }

    // MARK: - Shared Components

    private func sectionHeader(icon: String, color: Color, title: String) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [color, color.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 24, height: 24)

                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
        }
    }

    private func optionToggle(
        icon: String,
        iconColor: Color,
        label: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 16)
            Text(label)
                .font(.system(size: 12, weight: .medium, design: .rounded))
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .padding(.vertical, 4)
    }

    // MARK: - Test Button & Results

    private var testButton: some View {
        Button {
            isTesting = true
            Task {
                testResult = await store.testConnection()
                isTesting = false
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("Test")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .foregroundStyle(.white)
            .background {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.blue, .blue.opacity(0.8)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: .blue.opacity(0.3), radius: 4, y: 2)
            }
        }
        .buttonStyle(RequestButtonStyle())
        .disabled(isTesting)
    }

    @ViewBuilder
    private var testFeedback: some View {
        if isTesting {
            Text("Connecting...").foregroundStyle(.secondary)
        } else if case .success = testResult {
            Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }
}

// MARK: - Settings Text Field

private struct SettingsTextField: View {
    let icon: String
    let placeholder: String
    var hint: String? = nil
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isFocused ? Color.blue.opacity(0.15) : Color.primary.opacity(0.08))
                        .frame(width: 28, height: 28)

                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isFocused ? .blue : .primary.opacity(0.6))
                }

                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .regular, design: .rounded))
                    .focused($isFocused)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.8))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isFocused ? Color.blue.opacity(0.6) : Color.primary.opacity(0.15), lineWidth: 1)
            }
            .shadow(color: isFocused ? .blue.opacity(0.15) : .black.opacity(0.05), radius: 4, y: 2)

            if let hint = hint {
                Text(hint)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.7))
                    .padding(.leading, 4)
            }
        }
        .animation(.controlFeedback, value: isFocused)
    }
}

// MARK: - Settings Secure Field

private struct SettingsSecureField: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    @FocusState private var isFocused: Bool
    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(isFocused ? Color.blue.opacity(0.15) : Color.primary.opacity(0.08))
                    .frame(width: 28, height: 28)

                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isFocused ? .blue : .primary.opacity(0.6))
            }

            ZStack {
                if isRevealed {
                    TextField(placeholder, text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .regular, design: .rounded))
                        .focused($isFocused)
                } else {
                    SecureField(placeholder, text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .regular, design: .rounded))
                        .focused($isFocused)
                }
            }

            Button {
                isRevealed.toggle()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 28, height: 28)

                    Image(systemName: isRevealed ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.5))
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.8))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isFocused ? Color.blue.opacity(0.6) : Color.primary.opacity(0.15), lineWidth: 1)
        }
        .shadow(color: isFocused ? .blue.opacity(0.15) : .black.opacity(0.05), radius: 4, y: 2)
        .animation(.controlFeedback, value: isFocused)
    }
}

// MARK: - Duration Pill

private struct DurationPill: View {
    let label: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(isSelected ? .white : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background {
                    Capsule()
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(isHovering ? 0.1 : 0.05))
                }
                .overlay {
                    Capsule()
                        .strokeBorder(isSelected ? Color.clear : Color.primary.opacity(0.1), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.controlFeedback, value: isSelected)
        .animation(.controlFeedback, value: isHovering)
    }
}

// MARK: - Action Button

/// Lock immediately, but don't flash disabled styling for a fast local request.
private struct RequestButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.72)
            .animation(.controlFeedback.delay(isEnabled ? 0 : 0.2), value: isEnabled)
    }
}

private struct ActionButton: View {
    enum Style { case primary, destructive }

    let title: String
    let icon: String
    let style: Style
    let isLoading: Bool
    let action: () -> Void

    @State private var isHovering = false

    private var backgroundColor: Color {
        switch style {
        case .primary: return .green
        case .destructive: return .orange
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [backgroundColor, backgroundColor.opacity(0.8)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: backgroundColor.opacity(isHovering ? 0.5 : 0.35), radius: 4, y: 2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.2), lineWidth: 1)
            }
        }
        .buttonStyle(RequestButtonStyle())
        .disabled(isLoading)
        .onHover { isHovering = $0 }
        .animation(.controlFeedback, value: isHovering)
    }
}

// MARK: - Footer Button

private struct FooterButton: View {
    let title: String
    let icon: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
            }
            .foregroundStyle(isHovering ? .primary : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.1 : 0))
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.controlFeedback, value: isHovering)
    }
}

#Preview {
    ContentView()
        .environmentObject(PiHoleStore())
}
