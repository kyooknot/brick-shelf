import SwiftUI

@main
struct BrickShelfApp: App {
    @State private var store = ShelfStore()
    @State private var tab = "shelf"
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"

    init() {
        let nav = UINavigationBar.appearance()
        if let big = UIFont(name: Theme.fredoka(.semibold), size: 36) { nav.largeTitleTextAttributes = [.font: big] }
        if let small = UIFont(name: Theme.fredoka(.semibold), size: 18) { nav.titleTextAttributes = [.font: small] }
    }

    var body: some Scene {
        WindowGroup {
            // Plain adaptive TabView: Settings is its own tab, so iOS 26/27 places the
            // nav (Shelf / Settings) on the Duo's trailing rail and at the bottom when
            // narrow — the same standard behaviour as the other apps.
            TabView(selection: $tab) {
                ShelfView().tabItem { Label("Shelf", systemImage: "square.grid.2x2.fill") }.tag("shelf")
                SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag("settings")
            }
                .environment(store)
                .tint(Theme.brick)
                .font(Theme.text(.body))
                // Fill the whole display (incl. the Duo's status strip) with the app
                // colour instead of leaving a black system bar at the edges.
                .background(Theme.ground.ignoresSafeArea())
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .task {
                    await store.load()
                    await store.checkAdmin()
                }
                .onChange(of: phase) { _, p in
                    if p == .active, store.loaded { Task { await store.load() } }
                }
        }
    }
}
