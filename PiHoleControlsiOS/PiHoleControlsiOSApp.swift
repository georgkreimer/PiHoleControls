import SwiftUI
import PiHoleKit
import WidgetKit

@main
struct PiHoleControlsiOSApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--ui-testing"),
               ProcessInfo.processInfo.arguments.contains("--widget-preview") {
                WidgetPreviewScreen()
            } else if ProcessInfo.processInfo.arguments.contains("--ui-testing"),
                      ProcessInfo.processInfo.arguments.contains("--dashboard-preview") {
                DashboardPreviewScreen()
            } else {
                ContentView()
            }
            #else
            ContentView()
            #endif
        }
    }
}

struct ContentView: View {
    private let configurations = PiHoleWidgetRuntime.configurations
    @State private var servers = PiHoleWidgetRuntime.configurations.servers
    @State private var showScanner = false
    @State private var pending: PairingConfiguration?
    @State private var pairingReview: PairingReview?
    @State private var errorMessage: String?
    @State private var selectedServerID = PiHoleWidgetRuntime.store.preferredServerID
    @State private var showSettings = false
    @State private var scanAfterSettings = false
    @State private var configurationRevision = 0
    @State private var newServer: ServerConfiguration?

    private struct PairingReview: Identifiable {
        let id = UUID()
        let pairing: PairingConfiguration
    }


    private var selectedServer: ServerConfiguration? {
        servers.first { $0.id == selectedServerID } ?? servers.first
    }

    var body: some View {
        NavigationStack {
            Group {
                if let server = selectedServer {
                    DashboardView(server: server, token: configurations.retrieveToken(for: server), onSettings: { showSettings = true })
                        .id("\(server.id)-\(configurationRevision)")
                } else {
                    ContentUnavailableView {
                        Label {
                            Text("Connect your Pi-hole")
                        } icon: {
                            Image("PiHoleMark").resizable().scaledToFit().frame(width: 56, height: 64)
                        }
                    } description: {
                        Text("Add a server to check DNS activity and pause blocking, or pair with your Mac.")
                    } actions: {
                        Button("Add a Server") { newServer = ServerConfiguration(name: "", host: "") }
                            .buttonStyle(.borderedProminent)
                        Button("Pair with Mac", systemImage: "qrcode.viewfinder") { showScanner = true }
                    }
                }
            }
            .navigationTitle(selectedServer?.name ?? "Pi-hole Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if servers.count > 1, let server = selectedServer {
                    ToolbarItem(placement: .principal) {
                        Picker("Server", selection: Binding(get: { server.id }, set: { select($0) })) {
                            ForEach(servers) { Text($0.name).tag($0.id) }
                        }
                        .pickerStyle(.menu).font(.headline)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
            }
            .sheet(item: $newServer) { server in
                ServerEditorView(server: server, isExisting: false, configurations: configurations,
                    onSaved: { reloadServers(selecting: $0.id) }, onDeleted: { _ in })
            }
            .sheet(isPresented: $showSettings, onDismiss: {
                if scanAfterSettings {
                    scanAfterSettings = false
                    showScanner = true
                }
            }) {
                ServerSettingsView(servers: servers, configurations: configurations, onSaved: { server in
                    reloadServers(selecting: server.id)
                }, onDeleted: { server in
                    configurations.delete(server.id)
                    PiHoleWidgetRuntime.store.removeStatus(for: server.id)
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
            reloadServers(selecting: server.id)
            pairingReview = nil
        } catch {
            pairingReview = nil
            errorMessage = "Could not save pairing. The code may have expired or Keychain access failed."
        }
    }

    private func reloadServers(selecting id: UUID? = nil) {
        servers = configurations.servers
        configurationRevision += 1
        select(id ?? selectedServer?.id)
    }

    private func select(_ id: UUID?) {
        selectedServerID = id
        PiHoleWidgetRuntime.store.preferredServerID = id
        WidgetCenter.shared.reloadTimelines(ofKind: PiHoleShared.widgetKind)
    }
}
