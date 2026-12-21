import SwiftUI
import LocalAuthentication

@main
struct CheckInApp: App {
    init() {
        #if DEBUG && os(macOS)
        if CommandLine.arguments.contains("--visual-check") {
            Task { @MainActor in
                do { try await visualCheck(Garage()); exit(0) }
                catch { print(error); exit(1) }
            }
        }
        #endif
    }
    var body: some Scene {
        #if os(macOS)
        Window("Check-in", id: "garage") { AccessView() }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 1200, height: 776)
        #else
        WindowGroup { AccessView() }
        #endif
    }
}

struct AccessView: View {
    @AppStorage("requireUnlock") private var requireUnlock = false
    @Environment(\.scenePhase) private var phase
    @State private var authorized = false
    @State private var reason: String?
    var body: some View {
        Group {
            if requireUnlock && !authorized {
                ContentUnavailableView {
                    Label("Garage locked", systemImage: "lock.fill")
                } description: { Text(reason ?? "Use your device credentials to continue.") }
                actions: {
                    Button("Unlock") {
                        Task {
                            do { authorized = try await authenticate() }
                            catch { reason = error.localizedDescription }
                        }
                    }.buttonStyle(.borderedProminent)
                }
            } else {
                RootView()
            }
        }
        .onChange(of: phase) { _, phase in
            if phase == .background { authorized = false }
        }
        .onChange(of: requireUnlock) { _, enabled in authorized = enabled }
    }
}

func authenticate() async throws -> Bool {
    try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Access your Check-in garage")
}
