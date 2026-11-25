#if os(macOS)
import SwiftUI

/// Returns a user-confirmed pairing origin, never updates the Mac's saved server.
struct TailscaleDiscoveryView: View {
    let host: String
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var status: TailscaleDiscovery.Status?
    @State private var failure: String?
    @State private var selectedDeviceID: String?
    @State private var selectedAddress = ""
    @State private var requestID: UUID?
    @State private var isLoading = false

    private var selectedDevice: TailscaleDiscovery.Device? {
        status?.devices.first { $0.id == selectedDeviceID }
    }

    private var suggestion: String? {
        guard let selectedDevice else { return nil }
        return try? TailscaleDiscovery.suggestedURL(host: host, peer: selectedDevice.peer, address: selectedAddress)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tailscale Pairing Address").font(.headline)
            Text("Choose the device running Pi-hole. Only devices in your tailnet are shown, not VPN provider endpoints.")
            Text("Your iPhone must be connected to Tailscale with access to this device. Your Mac's saved server stays unchanged.")
                .foregroundStyle(.secondary)

            HStack {
                Button(isLoading ? "Reading Status..." : "Read Local Tailscale Status") {
                    selectedDeviceID = nil
                    selectedAddress = ""
                    status = nil
                    failure = nil
                    isLoading = true
                    requestID = UUID()
                }
                .disabled(isLoading)
                if isLoading { ProgressView().controlSize(.small) }
            }

            if let failure {
                Text(failure).foregroundStyle(.red).textSelection(.enabled)
                Text("Automatic discovery is unavailable for this attempt. In Terminal, run `tailscale status --json` (or `/Applications/Tailscale.app/Contents/MacOS/Tailscale status --json`) and manually enter your Pi-hole device's tailnet address in pairing. Open Tailscale yourself if needed. This app will not request elevation or change sandbox permissions.")
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }

            if let status {
                Text("Local Tailscale state: \(status.backendState ?? "Unknown")").font(.caption)
                if status.backendState != "Running" {
                    Text("Tailscale is not running. Open the Tailscale app to connect, then read status again. Listed devices may be stale.")
                        .foregroundStyle(.orange)
                }
                if let suffix = status.tailnetSuffix {
                    Text("Address format: hostname.\(suffix)").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Your tailnet's DNS suffix was not reported. Enter the Pi-hole device's address manually in pairing.")
                        .foregroundStyle(.orange)
                }
                if status.currentTailnet?.magicDNSEnabled == false {
                    Text("MagicDNS is disabled for this tailnet. Enable it in Tailscale or choose an IP address below.")
                        .foregroundStyle(.orange)
                }
                if status.devices.isEmpty, status.tailnetSuffix != nil {
                    Text("No devices with a hostname in your tailnet were reported.")
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(status.devices(matching: host)) { device in
                            deviceRow(device)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 220)
            }

            if let selectedDevice {
                Picker("Pairing Address", selection: $selectedAddress) {
                    ForEach(TailscaleDiscovery.addresses(for: selectedDevice.peer), id: \.self) { address in
                        Text(address).tag(address)
                    }
                }
                if let suggestion { Text(suggestion).textSelection(.enabled).font(.callout.monospaced()) }
                else { Text("A safe pairing URL could not be constructed from the configured HTTP(S) address.").foregroundStyle(.red) }
                Text("Connectivity has not been verified. Pi-hole must listen on this address and port; tailnet access rules must allow it. HTTPS still requires a certificate valid for the chosen address. No certificate bypass is transferred.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Use for Pairing") {
                    guard let suggestion else { return }
                    onSelect(suggestion)
                    dismiss()
                }
                .disabled(suggestion == nil || status?.backendState != "Running" || isLoading)
            }
        }
        .font(.system(size: 12))
        .padding(20)
        .frame(width: 500)
        .task(id: requestID) {
            guard requestID != nil else { return }
            defer { isLoading = false }
            do { status = try await TailscaleDiscovery().discover() }
            catch is CancellationError { }
            catch { failure = error.localizedDescription }
        }
        .onChange(of: host) {
            requestID = nil
            status = nil
            selectedDeviceID = nil
            selectedAddress = ""
            failure = nil
        }
    }

    private func deviceRow(_ device: TailscaleDiscovery.Device) -> some View {
        let peer = device.peer
        let addresses = TailscaleDiscovery.addresses(for: peer)
        let match = TailscaleDiscovery.match(host: host, peer: peer)
        return Button {
            selectedDeviceID = device.id
            selectedAddress = addresses.first ?? ""
        } label: {
            HStack(alignment: .top) {
                Image(systemName: selectedDeviceID == device.id ? "largecircle.fill.circle" : "circle")
                VStack(alignment: .leading, spacing: 2) {
                    Text(peer.displayName + (device.isSelf ? " (this Mac)" : "")).fontWeight(.medium)
                    Text([peer.online.map { $0 ? "Online" : "Offline" } ?? "Status unknown", peer.os ?? "OS unknown"].joined(separator: " | "))
                    if let dns = addresses.first { Text(dns).textSelection(.enabled) }
                    if match == .exact { Text("Matches configured tailnet address (not service verification)") }
                    if match == .nameCandidate { Text("Name candidate only; confirm this device") }
                    if addresses.isEmpty { Text("No usable tailnet address") }
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(addresses.isEmpty)
        .padding(8)
        .background(selectedDeviceID == device.id ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
#endif
