import SwiftUI
import PiHoleKit
import WidgetKit

struct ServerSettingsView: View {
    let servers: [ServerConfiguration]
    let configurations: ServerConfigurationStore
    let onSaved: (ServerConfiguration) -> Void
    let onDeleted: (ServerConfiguration) -> Void
    let onPair: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing: ServerConfiguration?
    @AppStorage(PiHoleShared.pauseDurationKey, store: PiHoleWidgetRuntime.defaults) private var pauseSeconds = 300

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(servers) { server in
                        Button { editing = server } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "server.rack").foregroundStyle(.blue)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(server.name).foregroundStyle(.primary)
                                    Text(server.host).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .accessibilityHint("Edit server connection and credentials")
                    }
                    Button("Add Server", systemImage: "plus.circle.fill") {
                        editing = ServerConfiguration(name: "", host: "")
                    }
                } header: {
                    Text("Servers")
                } footer: {
                    Text("Choose a server on the dashboard to control it. Credentials are stored only in Keychain.")
                }

                Section("Quick Controls") {
                    Picker("Default Pause", selection: $pauseSeconds) {
                        ForEach(PiHoleShared.pauseDurations, id: \.self) { seconds in
                            Text("\(seconds / 60) Minutes").tag(seconds)
                        }
                    }
                    .accessibilityIdentifier("default-pause-duration")
                    Text("Used by the dashboard's quick pause and all widgets. Each widget controls only its selected server.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section {
                    Button("Pair with Mac", systemImage: "qrcode.viewfinder", action: onPair)
                } footer: {
                    Text("On your Mac, open Settings and choose Pair iPhone. Keep the code private: it contains your Pi-hole credential.")
                }
            }
            .navigationTitle("Settings")
            .onChange(of: pauseSeconds) { WidgetCenter.shared.reloadTimelines(ofKind: PiHoleShared.widgetKind) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $editing) { server in
                ServerEditorView(server: server, isExisting: servers.contains { $0.id == server.id },
                                 configurations: configurations, onSaved: onSaved, onDeleted: onDeleted)
            }
        }
    }
}

struct ServerEditorView: View {
    let server: ServerConfiguration
    let isExisting: Bool
    let configurations: ServerConfigurationStore
    let onSaved: (ServerConfiguration) -> Void
    let onDeleted: (ServerConfiguration) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var name: String
    @State private var host: String
    @State private var token: String
    @State private var allowSelfSignedCert: Bool
    @State private var testTask: Task<Void, Never>?
    @State private var testSucceeded = false
    @State private var testMessage: String?
    @State private var saveError: String?
    @State private var confirmDelete = false

    init(server: ServerConfiguration, isExisting: Bool, configurations: ServerConfigurationStore,
         onSaved: @escaping (ServerConfiguration) -> Void, onDeleted: @escaping (ServerConfiguration) -> Void) {
        self.server = server
        self.isExisting = isExisting
        self.configurations = configurations
        self.onSaved = onSaved
        self.onDeleted = onDeleted
        _name = State(initialValue: server.name)
        _host = State(initialValue: server.host)
        _token = State(initialValue: configurations.retrieveToken(for: server) ?? "")
        _allowSelfSignedCert = State(initialValue: server.allowSelfSignedCert)
    }

    private var normalizedHost: String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    private var validationMessage: String? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Enter a name for this server." }
        guard let url = URLComponents(string: normalizedHost),
              ["http", "https"].contains(url.scheme ?? ""),
              let hostname = url.host, !hostname.isEmpty,
              url.user == nil, url.password == nil, url.path.isEmpty,
              url.query == nil, url.fragment == nil, url.url != nil,
              url.port.map({ (1...65535).contains($0) }) ?? true,
              !normalizedHost.contains("\\"), !normalizedHost.contains("%"),
              !normalizedHost.contains(where: { $0.isWhitespace })
        else { return "Enter an http:// or https:// address, with an optional port but no /admin path or embedded credentials." }
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !token.contains(where: { $0.isNewline }) else { return "Enter the Pi-hole API token or app password." }
        return nil
    }

    private var draft: ServerConfiguration {
        ServerConfiguration(id: server.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                            host: normalizedHost, allowSelfSignedCert: allowSelfSignedCert)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Connection") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Name").font(.caption).foregroundStyle(.secondary)
                        TextField("Home Pi-hole", text: $name).textContentType(.nickname)
                            .accessibilityLabel("Name")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Server address").font(.caption).foregroundStyle(.secondary)
                        TextField("https://pi.hole", text: $host)
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("Server address")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("API token or app password").font(.caption).foregroundStyle(.secondary)
                        SecureField("Required", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .privacySensitive()
                        .accessibilityLabel("API token or app password")
                    }
                }

                Section {
                    Toggle("Allow Unverified Certificates", isOn: $allowSelfSignedCert)
                    if allowSelfSignedCert {
                        Label("Certificate verification is disabled. This can allow interception; use only for a trusted server.",
                              systemImage: "exclamationmark.shield")
                            .foregroundStyle(.orange).font(.footnote)
                    }
                    if normalizedHost.lowercased().hasPrefix("http://") {
                        Label("HTTP does not encrypt your credential. Use a trusted network or VPN.",
                              systemImage: "lock.open").foregroundStyle(.orange).font(.footnote)
                    }
                } header: {
                    Text("Security")
                } footer: {
                    Text("For Pi-hole v6, use an app password. For v5, use the legacy API token. Your credential is saved in Keychain, never in preferences.")
                }

                Section {
                    Button(action: testConnection) {
                        HStack {
                            Label("Test Connection", systemImage: "network")
                            Spacer()
                            if testTask != nil { ProgressView() }
                        }
                    }
                    .disabled(validationMessage != nil || testTask != nil || scenePhase != .active)
                    if let testMessage {
                        Label(testMessage, systemImage: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(testSucceeded ? .green : .orange)
                    }
                } footer: {
                    Text("Tests the current fields without saving. Supports both Pi-hole v5 and v6.")
                }

                if let validationMessage {
                    Section { Text(validationMessage).font(.footnote).foregroundStyle(.secondary) }
                }
                if let saveError {
                    Section { Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
                if isExisting {
                    Section {
                        Button("Delete Server", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Removes only this saved connection. It does not change Pi-hole or any other server.")
                    }
                }
            }
            .navigationTitle(isExisting ? "Edit Server" : "Add Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(validationMessage != nil || testTask != nil)
                }
            }
            .confirmationDialog("Delete \(server.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Server", role: .destructive) {
                    cancelTest()
                    do {
                        try configurations.deleteToken(for: server)
                        onDeleted(server)
                        dismiss()
                    } catch {
                        saveError = "Could not delete the credential from Keychain. The server has not been removed."
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes this server and its saved credential from this device. Other servers are not affected.")
            }
            .onChange(of: draft) { _, _ in invalidateTest() }
            .onChange(of: token) { _, _ in invalidateTest() }
            .onChange(of: scenePhase) { _, phase in if phase != .active { invalidateTest() } }
            .onDisappear { cancelTest() }
        }
    }

    private func testConnection() {
        guard validationMessage == nil, scenePhase == .active,
              let client = PiHoleClient(host: draft.host, token: token, allowSelfSignedCert: allowSelfSignedCert) else { return }
        testMessage = nil
        testTask = Task { @MainActor in
            do {
                let enabled = try await client.fetchStatus(allowLegacyFallback: true)
                guard !Task.isCancelled else { return }
                testSucceeded = true
                testMessage = enabled ? "Connected. Blocking is active." : "Connected. Blocking is paused."
            } catch {
                guard !Task.isCancelled else { return }
                testSucceeded = false
                // Network errors may contain request URLs with v5 query credentials.
                testMessage = "Could not connect. Check the address, credential, certificate settings, and network access."
            }
            testTask = nil
        }
    }

    private func cancelTest() {
        testTask?.cancel()
        testTask = nil
    }

    private func invalidateTest() {
        cancelTest()
        testMessage = nil
        saveError = nil
    }

    private func save() {
        guard validationMessage == nil else { return }
        let server = draft
        do {
            // Never persist a configuration whose credential failed to reach Keychain.
            try configurations.saveToken(token, for: server)
            if isExisting { configurations.update(server) } else { configurations.add(server) }
            onSaved(server)
            dismiss()
        } catch {
            saveError = "Could not save the credential to Keychain. The server has not been changed."
        }
    }
}
