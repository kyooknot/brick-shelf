import Foundation
import Observation

/// The shelf as the app sees it: live from the server when reachable, the last saved
/// listing otherwise. Also holds the grown-ups state.
@MainActor @Observable
final class ShelfStore {
    private(set) var sets: [BrickSet] = []
    private(set) var owners: [String] = []   // filled from the server (GET /api/sets -> owners)
    private(set) var offline = false
    private(set) var loaded = false
    private(set) var isAdmin = Keychain.token != nil
    var message: String?

    private var polling = false

    func set(_ number: String) -> BrickSet? { sets.first { $0.number == number } }
    var hasMega: Bool { sets.contains(where: \.isMega) }

    func load() async {
        do {
            var req = URLRequest(url: API.url("/api/sets"))
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await API.session.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let shelf = try JSONDecoder().decode(Shelf.self, from: data)
            apply(shelf)
            offline = false
            Library.saveShelf(data)
            Library.prune(keeping: Set(shelf.sets.map(\.number)))
            prefetchPictures()
            if shelf.sets.contains(where: \.isDownloading) { poll() }
        } catch {
            if let saved = Library.savedShelf() { apply(saved) }
            offline = true
        }
        loaded = true
    }

    private func apply(_ s: Shelf) {
        // Newest first, like the website.
        sets = s.sets.sorted { ($0.added ?? 0) > ($1.added ?? 0) }
        owners = s.owners
    }

    /// Box art and booklet covers are small; keep them all so the shelf looks right offline.
    private func prefetchPictures() {
        let paths = sets.flatMap { s in [s.image].compactMap { $0 } + s.booklets.compactMap(\.cover) }
        Task.detached(priority: .utility) {
            for p in paths where !Library.has(p) { _ = try? await Library.fetch(p) }
        }
    }

    /// While the server is fetching a set's manuals, refresh every few seconds.
    private func poll() {
        guard !polling else { return }
        polling = true
        Task {
            defer { polling = false }
            for _ in 0..<60 {
                try? await Task.sleep(for: .seconds(3))
                await load()
                if !sets.contains(where: \.isDownloading) { break }
            }
        }
    }

    // MARK: grown-ups

    func checkAdmin() async {
        #if DEBUG
        // Screenshot runs: show the grown-ups controls without a token (server calls still need one).
        if UserDefaults.standard.bool(forKey: "screenshotAdmin") { isAdmin = true; return }
        #endif
        guard Keychain.token != nil else { isAdmin = false; return }
        if let ok = try? await API.isAdmin() {
            isAdmin = ok
            if !ok { Keychain.token = nil }   // expired, or the server's secret was rotated
        }
    }

    func unlock(pin: String) async throws {
        Keychain.token = try await API.unlock(pin: pin)
        isAdmin = true
    }

    func lock() {
        Keychain.token = nil
        isAdmin = false
    }

    /// Runs a grown-ups action, then reloads. Errors become `message`.
    func perform(_ action: () async throws -> Void) async {
        do {
            try await action()
        } catch let f as API.Failure where f.isForbidden {
            lock()
            message = "Grown-ups mode has signed out. Unlock it again with the PIN."
        } catch {
            message = error.localizedDescription
        }
        await load()
    }

    // MARK: builders

    func addBuilder(_ name: String) async {
        await perform { try await API.addBuilder(name) }
    }

    /// Renames on the server (which re-tags the sets), then carries this device's
    /// bookmarks and the selected chip over to the new name.
    func renameBuilder(_ old: String, to new: String) async {
        let name = new.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name != old else { return }
        await perform {
            try await API.renameBuilder(old, to: name)
            Bookmarks.rename(old, to: name)
            if UserDefaults.standard.string(forKey: "builder") == old { UserDefaults.standard.set(name, forKey: "builder") }
        }
    }

    /// Removes the builder; their sets stay on the shelf, untagged.
    func removeBuilder(_ name: String) async {
        await perform {
            try await API.removeBuilder(name)
            if UserDefaults.standard.string(forKey: "builder") == name { UserDefaults.standard.set(everyone, forKey: "builder") }
        }
    }

    // MARK: offline manuals

    var allBooklets: [Booklet] { sets.flatMap(\.booklets) }
    var missingBytes: Int { allBooklets.filter { !Library.has($0.pdf) }.compactMap(\.size).reduce(0, +) }
    private(set) var savingAll = false
    private(set) var savedCount = 0

    /// Saves every manual on this device, one at a time.
    func saveAll() async {
        guard !savingAll else { return }
        savingAll = true
        savedCount = 0
        defer { savingAll = false }
        for b in allBooklets {
            if !Library.has(b.pdf) {
                do { try await Library.fetch(b.pdf) } catch { message = "Stopped saving: \(error.localizedDescription)"; return }
            }
            savedCount += 1
        }
    }
}
