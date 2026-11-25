import SwiftUI
import PiHoleKit

struct PairingConfirmationView: View {
    let pairing: PairingConfiguration
    let onSave: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var acceptInsecureTLS = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Review Server") {
                    LabeledContent("Name", value: pairing.name)
                    LabeledContent("Address", value: pairing.host)
                    Text("The credential will be stored in Keychain. No connection is made during pairing.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if pairing.host.hasPrefix("http://") {
                        Text("HTTP does not encrypt your credential. Only connect over a network or VPN you trust.")
                            .foregroundStyle(.orange).font(.footnote)
                    }
                    if pairing.allowSelfSignedCert {
                        Toggle("Allow unverified certificates", isOn: $acceptInsecureTLS)
                        Text("Disabling certificate verification can allow interception. Only enable this if you understand the risk.")
                            .foregroundStyle(.orange).font(.footnote)
                    }
                }
                Button("Save Server") { onSave(acceptInsecureTLS) }
                    .disabled(pairing.allowSelfSignedCert && !acceptInsecureTLS)
            }
            .navigationTitle("Confirm Pairing")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
