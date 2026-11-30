import SwiftUI
import MatildaLegalCore

@main
struct MatildaLegalApp: App {
    @StateObject private var runtime: WorkspaceRuntime
    @AppStorage("matilda.legal.appearance") private var appearance = "system"
    private let configurationError: String?

    init() {
        var errorMessage: String?
        let configuration: LegalAppConfiguration
        do { configuration = try LegalAppConfiguration.fromEnvironment() }
        catch {
            configuration = LegalAppConfiguration()
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        _runtime = StateObject(wrappedValue: WorkspaceRuntime(configuration: configuration))
        configurationError = errorMessage
    }

    var body: some Scene {
        WindowGroup("Matilda Legal") {
            LegalLaunchView()
                .environmentObject(runtime)
                .errorBanner(configurationError)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .onAppear {
                    if CommandLine.arguments.contains("--smoke-native") {
                        NativeWindowProbe.observeExistingWindow()
                    }
                }
        }
        .defaultSize(width: 1360, height: 900)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Chat") {
                    Task { @MainActor in
                        do {
                            let id = try await runtime.newChat()
                            NotificationCenter.default.post(name: .matildaNewChat, object: nil, userInfo: ["chatId": id])
                        } catch { runtime.present(error: error) }
                    }
                }
                .keyboardShortcut("n", modifiers: .command)
                Button("Search") {
                    NotificationCenter.default.post(name: .matildaSearch, object: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
            }
            CommandMenu("View") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
            }
        }
    }
}
