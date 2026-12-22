import SwiftUI

@main
struct BrickShelfApp: App {
    @State private var store = ShelfStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"

    init() {
        let nav = UINavigationBar.appearance()
        if let big = UIFont(name: Theme.fredoka(.semibold), size: 36) { nav.largeTitleTextAttributes = [.font: big] }
        if let small = UIFont(name: Theme.fredoka(.semibold), size: 18) { nav.titleTextAttributes = [.font: small] }
    }

    var body: some Scene {
        WindowGroup {
            ShelfView()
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
