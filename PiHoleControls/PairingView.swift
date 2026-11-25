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

    private var normalizedHost: String? {
        PiHoleClient(host: host.trimmingCharacters(in: .whitespacesAndNewlines),
                     token: "pairing-address-validation")?.baseURL.absoluteString
    }

    var body: some View {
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
                    Text(normalizedHost ?? "Check your server address in Settings")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.disabled)
                }
                Spacer()
            }

            TextField("Pairing server address", text: $host)
                .textFieldStyle(.roundedBorder)
            Text("This address is only for the iPhone. Your Mac's saved server is unchanged.")
                .font(.caption).foregroundStyle(.secondary)

            Text("This QR code contains your current API token. Anyone who scans or photographs it can control your Pi-hole. Reveal it only in private.")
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
                        Text("Scan in PiHoleControls on iPhone. Import expires in \(max(0, Int(ceil(expiresAt.timeIntervalSince(context.date)))))s.")
                            .monospacedDigit()
                    } else {
                        Text("Hidden when you leave this app or after 5 minutes.")
                    }
                }
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            }

            Text("QR expiry only prevents import in this app. It does not revoke or expire the API token. To revoke access, change the credential in Pi-hole.")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if configurationChanged {
                Text("Server settings changed. Close this window and open Pair iPhone again.")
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
        .frame(width: 300)
        .background(.ultraThinMaterial)
        .task(id: expiresAt) {
            guard let expiresAt else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, expiresAt.timeIntervalSinceNow)))
                hideCode()
            } catch { /* Hiding or regenerating cancels the previous timeout. */ }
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
