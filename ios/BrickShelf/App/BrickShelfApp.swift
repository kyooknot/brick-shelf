import SwiftUI

@main
struct BrickShelfApp: App {
    @State private var store = ShelfStore()
    @Environment(\.scenePhase) private var phase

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
