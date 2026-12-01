import AppKit
import PiHoleKit
import SwiftUI

@MainActor
struct PairingView: View {
    @ObservedObject var store: PiHoleStore
    @State var host: String
    var onBack: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var qrImage: CGImage?
    @State private var expiresAt: Date?
    @State private var errorMessage: String?
    @State private var hasRevealed = false
    @State private var configurationChanged = false
    @State private var showTailnetPicker = false

    private var normalizedHost: String? {
        PiHoleClient(host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                     token: "pairing-address-validation")?.baseURL.absoluteString
    }

    var body: some View {
        Group {
            if showTailnetPicker {
                TailscaleDiscoveryView(host: host, onSelect: { address in
                    host = address
                    showTailnetPicker = false
                }, onCancel: { showTailnetPicker = false })
                .padding(16)
            } else {
                pairingContent
            }
        }
        .frame(width: 300)
        .background(.ultraThinMaterial)
        .task(id: expiresAt) {
            guard let expiresAt else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, expiresAt.timeIntervalSinceNow)))
                hideCode()
            } catch { }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in hideCode() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didHideNotification)) { _ in hideCode() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in hideCode() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { hideCode() } }
        .onChange(of: store.host) { _, _ in settingsChanged() }
        .onChange(of: host) { _, _ in hideCode() }
        .onChange(of: store.token) { _, _ in settingsChanged() }
        .onChange(of: store.allowSelfSignedCert) { _, _ in settingsChanged() }
        .onDisappear { hideCode() }
    }

    private var pairingContent: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to Settings")
                Image(systemName: "qrcode")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Pair iPhone")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                    Text("Connect your iPhone")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.disabled)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("iPhone server address").font(.caption.weight(.medium))
                    Spacer()
                    Button("Tailscale...") {
                        hideCode()
                        showTailnetPicker = true
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .accessibilityIdentifier("pairing-tailnet")
                }
                TextField("https://pi.hole", text: $host)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Pairing server address")
            }
            Text("Your Mac's saved address stays unchanged.")
                .font(.caption).foregroundStyle(.secondary)

            Text("This code contains your API credential. Reveal only in private.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .fixedSize(horizontal: false, vertical: true)

            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12).fill(.white)
                        if let qrImage, let expiresAt, context.date < expiresAt {
                            let side = CGFloat(qrImage.width * max(1, 224 / qrImage.width))
                            Image(decorative: qrImage, scale: 1)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: side, height: side)
                                .accessibilityLabel("Pairing QR code containing your API token")
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 28))
                                Text(hasRevealed ? "Pairing code hidden" : "Pairing code not revealed")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                            }
                            .foregroundStyle(.black)
                        }
                    }
                    .frame(width: 224, height: 224)
                    .privacySensitive()

                    if qrImage != nil, let expiresAt, context.date < expiresAt {
                        Text("Scan in the iPhone app. Expires in \(max(0, Int(ceil(expiresAt.timeIntervalSince(context.date)))))s.")
                            .monospacedDigit()
                    } else {
                        Text("Hidden when you leave this app or after 5 minutes.")
                    }
                }
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            }

            Text("The 5-minute import window does not expire your API credential.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            DisclosureGroup("Pairing security") {
                Text("Anyone who scans or photographs this code can control your Pi-hole. To revoke access, change the credential in Pi-hole.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)

            if configurationChanged {
                Text("Server settings changed. Go Back and open Pair iPhone again.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                if qrImage != nil {
                    Button("Hide Code") { hideCode() }
                }
                Spacer()
                Button(hasRevealed ? "Show New Code" : "Reveal QR Code") {
                    revealCode()
                }
                .buttonStyle(.borderedProminent)
                .disabled(configurationChanged)
            }
        }
        .padding(16)
    }

    private func revealCode() {
        hideCode()
        guard NSApp.isActive, !configurationChanged else { return }
        do {
            guard let normalizedHost else { throw PairingConfiguration.PairingError.invalidHost }
            let name = URLComponents(string: normalizedHost)?.host ?? "Pi-hole"
            let originalHost = PiHoleClient(host: store.host.trimmingCharacters(in: .whitespacesAndNewlines),
                                           token: "pairing-address-validation")?.baseURL.absoluteString
            let pairing = try PairingConfiguration(name: name, host: normalizedHost, token: store.token,
                                                   allowSelfSignedCert: normalizedHost == originalHost && store.allowSelfSignedCert)
            guard let rendered = PairingQRCode.image(for: try pairing.encodedString()) else {
                errorMessage = "Could not render the QR code. Try again."
                return
            }
            qrImage = rendered
            expiresAt = pairing.expiresAt
            hasRevealed = true
        } catch let error as PairingConfiguration.PairingError {
            errorMessage = error.localizedDescription
        } catch {
            // Never include an encoder error or payload in diagnostics: it may contain a credential.
            errorMessage = "Could not create a pairing code. Check your server settings."
        }
    }

    private func hideCode() {
        qrImage = nil
        expiresAt = nil
        errorMessage = nil
    }

    private func settingsChanged() {
        hideCode()
        configurationChanged = true
    }
}
