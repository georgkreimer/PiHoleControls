import SwiftUI
import PiHoleKit

@main
struct PiHoleControlsiOSApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    private let configurations: ServerConfigurationStore
    @State private var servers: [ServerConfiguration] = []
    @State private var showScanner = false
    @State private var pending: PairingConfiguration?
    @State private var pairingReview: PairingReview?
    @State private var errorMessage: String?
    @State private var selectedServerID: UUID?
    @State private var showSettings = false
    @State private var scanAfterSettings = false
    @State private var configurationRevision = 0

    private struct PairingReview: Identifiable {
        let id = UUID()
        let pairing: PairingConfiguration
    }

    init() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            configurations = ServerConfigurationStore(suiteName: "PiHoleControls.UITests.\(UUID())")
            return
        }
        #endif
        configurations = ServerConfigurationStore(suiteName: "group.com.littleappventures.PiHoleControls")
    }

    private var selectedServer: ServerConfiguration? {
        servers.first { $0.id == selectedServerID } ?? servers.first
    }

    var body: some View {
        NavigationStack {
            Group {
                if let server = selectedServer {
                    DashboardView(server: server, token: configurations.retrieveToken(for: server))
                        .id("\(server.id)-\(configurationRevision)")
                        .safeAreaInset(edge: .top, spacing: 0) {
                            HStack {
                                Label("Server", systemImage: "server.rack").foregroundStyle(.secondary)
                                Spacer()
                                Picker("Server", selection: Binding(get: { server.id }, set: { selectedServerID = $0 })) {
                                    ForEach(servers) { Text($0.name).tag($0.id) }
                                }
                                .pickerStyle(.menu)
                            }
                            .padding(.horizontal).padding(.vertical, 8)
                            .background(.bar)
                        }
                } else {
                    ContentUnavailableView {
                        Label("Connect Your Pi-hole", systemImage: "network.badge.shield.half.filled")
                    } description: {
                        Text("Add a server to check DNS activity and pause blocking, or pair with your Mac.")
                    } actions: {
                        Button("Add a Server") { showSettings = true }.buttonStyle(.borderedProminent)
                        Button("Pair with Mac", systemImage: "qrcode.viewfinder") { showScanner = true }
                    }
                }
            }
            .navigationTitle("Pi-hole Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
            }
            .onAppear { reloadServers() }
            .sheet(isPresented: $showSettings, onDismiss: {
                if scanAfterSettings {
                    scanAfterSettings = false
                    showScanner = true
                }
            }) {
                ServerSettingsView(servers: servers, configurations: configurations, onSaved: { server in
                    selectedServerID = server.id
                    reloadServers()
                }, onDeleted: { server in
                    configurations.delete(server.id)
                    reloadServers()
                }, onPair: {
                    scanAfterSettings = true
                    showSettings = false
                })
            }
            .sheet(isPresented: $showScanner, onDismiss: {
                if let pending {
                    pairingReview = PairingReview(pairing: pending)
                    self.pending = nil
                }
            }) {
                PairingScannerView { value in
                    do {
                        pending = try PairingConfiguration.decode(value)
                        showScanner = false
                    } catch {
                        errorMessage = "This code is invalid or expired. Generate a new pairing code on your Mac."
                        showScanner = false
                    }
                }
            }
            // The presentation owns its payload; a Boolean sheet can capture nil
            // before the scanner's state update and render an empty confirmation.
            .sheet(item: $pairingReview) { review in
                PairingConfirmationView(pairing: review.pairing) { accepted in
                    save(review.pairing, acceptInsecureTLS: accepted)
                }
            }
            .alert("Pairing Failed", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK") { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func save(_ pairing: PairingConfiguration, acceptInsecureTLS: Bool) {
        do {
            _ = try PairingConfiguration.decode(pairing.encodedString())
            var server = configurations.servers.first { $0.host == pairing.host }
                ?? ServerConfiguration(name: pairing.name, host: pairing.host)
            server.name = pairing.name
            server.allowSelfSignedCert = pairing.allowSelfSignedCert && acceptInsecureTLS
            try configurations.saveToken(pairing.token, for: server)
            if configurations.servers.contains(where: { $0.id == server.id }) { configurations.update(server) }
            else { configurations.add(server) }
            selectedServerID = server.id
            reloadServers()
            pairingReview = nil
        } catch {
            pairingReview = nil
            errorMessage = "Could not save pairing. The code may have expired or Keychain access failed."
        }
    }

    private func reloadServers() {
        servers = configurations.servers
        if !servers.contains(where: { $0.id == selectedServerID }) {
            selectedServerID = servers.first?.id
        }
        configurationRevision += 1
    }
}
