import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var runtime: WorkspaceRuntime
    @Binding var openConnections: Bool
    let perform: NativeAction

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NativePageHeading(title: "Settings", subtitle: "Local workspace, privacy, credentials and destinations") {
                Button("Connections") { openConnections = true }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if openConnections { connections }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Workspace").font(.title3.bold())
                        LabeledContent("Interface", value: "Native SwiftUI · no Electron")
                        LabeledContent("Legal service", value: runtime.ready ? "Local stdio service connected" : "Not connected")
                        LabeledContent("Data location", value: runtime.configuration.dataRoot?.path ?? "Choose an explicit project/data root")
                            .font(.caption).textSelection(.enabled)
                        if let location = runtime.configuration.legacyWorkspace?.path {
                            LabeledContent("Read-only migration source", value: location).font(.caption).textSelection(.enabled)
                            Text("Migration reads the old workspace snapshot only when its explicit path is supplied and the new state file is absent. Credentials and original documents are never migrated into another authority scope.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Matilda integration").font(.title3.bold())
                        LabeledContent("Client SDK", value: "1.0.0 · official supplied Client SDK")
                        LabeledContent("Agent SDK", value: "1.0.0 · official supplied Agent SDK")
                        LabeledContent("Official Jev", value: "matilda-jev through System One")
                        Text("General chat, General Research, Legal Research, Document Review and custom agents remain separate roles. Auto, Instant and Deep control hosted turn depth; they do not invent a local or replacement Matilda model.")
                            .foregroundStyle(.secondary)
                        Text("No sign-in, live model call, real Keychain operation or external account delivery is claimed by compiling this workspace.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(24)
            }
        }
    }

    private var connections: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Connections").font(.title.bold())
            GroupBox {
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Image(systemName: "person.badge.key").font(.title2)
                        VStack(alignment: .leading) { Text("Matilda Agent SDK and Jev").font(.headline); Text("Separate legal-workspace authentication").foregroundStyle(.secondary) }
                        Spacer()
                        Text(runtime.connectedMatilda ? "SDK session available" : "No active SDK session")
                            .foregroundStyle(runtime.connectedMatilda ? .green : .secondary)
                    }
                    Text(runtime.connectedMatilda ? "The stored session has been restored or signed in for this process. This does not imply any particular model turn, provider account or Jev passage was successful." : "Select Restore stored session or Sign in explicitly. A previous saved connection record on its own is not a live session.")
                        .foregroundStyle(.secondary)
                    LabeledContent("Keychain", value: runtime.keychainState == .available ? "Scoped save/read succeeded" : runtime.keychainState == .unavailable ? "Unavailable or permission denied" : "Not checked")
                    Text("Only this app's matilda.tokens records, in its scoped legal credential namespace, are used. Original Matilda and Jev Personal Assistant records are not read.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Restore stored session") { perform { _ = try await runtime.restoreAuthentication() } }
                        Button("Sign in with supported browser flow") { perform { try await runtime.signIn() } }.buttonStyle(.borderedProminent)
                        if runtime.connectedMatilda { Button("Sign out") { perform { try await runtime.signOut() } } }
                    }
                    .disabled(runtime.authInProgress)
                    if runtime.authInProgress { ProgressView("Matilda sign-in in progress").controlSize(.small) }
                }.padding(8)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Email and team destinations").font(.headline)
                    Text("No external provider adapter is connected yet. Configure provider access only after choosing exact destinations and permissions; no notification or inbox-import permission is bundled into Matilda sign-in.")
                        .foregroundStyle(.secondary)
                    ForEach([("Email / Gmail", "email"), ("Microsoft", "microsoft"), ("Slack", "slack"), ("Teams", "teams")], id: \.1) { provider, identifier in
                        let saved = runtime.snapshot?.connections.filter { $0.provider.rawValue == identifier || (identifier == "email" && $0.provider == .gmail) }
                        HStack {
                            Text(provider)
                            Spacer()
                            Text(saved?.contains { $0.status == .connected } == true ? "Recorded connection; verify provider" : "Not connected")
                                .font(.caption).foregroundStyle(.secondary)
                            Button("Provider setup required") {}.disabled(true)
                        }
                        Divider()
                        HStack {
                            Text("Notifications: \(saved?.contains { $0.notificationPermission } == true ? "recorded enabled" : "off")")
                            Text("Message import: \(saved?.contains { $0.readMessagesPermission } == true ? "recorded enabled" : "off")")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("A saved preference cannot create provider access. This build does not send mail/post messages, access personal communications or expose private document content to a public search.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }
        }
    }
}
