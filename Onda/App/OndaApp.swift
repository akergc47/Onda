import SwiftUI

@main
struct OndaApp: App {
    @StateObject private var store = LibraryStore.shared
    @StateObject private var player = AudioPlayer.shared
    @StateObject private var telegram = TelegramService.shared
    @StateObject private var app = AppState.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasInBackground = false

    init() {
        Pref.registerDefaults()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(player)
                .environmentObject(telegram)
                .environmentObject(app)
                .modifier(AppearanceModifier())
                .tint(Theme.accent)
                .onAppear { telegram.startIfPossible() }
                .task {
                    // Mientras la app está abierta, revisa cada 30 min si ya toca actualizar "Lo más escuchado".
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 30 * 60 * 1_000_000_000)
                        store.refreshMonthlyTopIfStale()
                    }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { store.saveNow() }
            if phase == .background { wasInBackground = true }
            if phase == .active && wasInBackground {
                // Volviste a abrir la app: se actualiza "Lo más escuchado del mes".
                wasInBackground = false
                store.refreshMonthlyTop()
            }
        }
    }
}

extension View {
    /// Vuelve a inyectar los objetos compartidos (útil dentro de hojas modales).
    @MainActor
    func withAppEnvironment() -> some View {
        self
            .environmentObject(LibraryStore.shared)
            .environmentObject(AudioPlayer.shared)
            .environmentObject(TelegramService.shared)
            .environmentObject(AppState.shared)
            .modifier(AppearanceModifier())
            .tint(Theme.accent)
    }
}
