import SwiftUI

struct PairingActions: View {
    let isConfigured: Bool
    let onPair: () -> Void
    let onTailnet: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onPair) { Label("Pair iPhone", systemImage: "qrcode") }
            Button(action: onTailnet) { Label("Tailnet Address", systemImage: "network") }
        }
        .font(.system(size: 11, weight: .medium))
        .labelStyle(.titleAndIcon)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!isConfigured)
    }
}
