import SwiftUI

struct PairingActions: View {
    let isConfigured: Bool
    let onPair: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onPair) { Label("Pair iPhone", systemImage: "qrcode") }
        }
        .font(.system(size: 11, weight: .medium))
        .labelStyle(.titleAndIcon)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!isConfigured)
    }
}
