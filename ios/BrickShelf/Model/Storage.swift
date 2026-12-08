import Foundation
import Security

/// The grown-ups token (1 year, from the PIN). Keychain, not UserDefaults, so it isn't in
/// a plain backup file the kids could copy.
enum Keychain {
    private static let account = "admin-token"
    private static let service = "com.example.BrickShelf"

    static var token: String? {
        get {
            var out: CFTypeRef?
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service, kSecAttrAccount as String: account,
                                    kSecReturnData as String: true]
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        set {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service, kSecAttrAccount as String: account]
            SecItemDelete(q as CFDictionary)
            guard let newValue else { return }
            var add = q
            add[kSecValueData as String] = Data(newValue.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

/// Files kept on the device for offline use, mirroring the server's /files/ paths under
/// Application Support (which iOS doesn't evict, unlike Caches).
enum Library {
    static let root: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    /// "/files/72044/72044-1of2.pdf" → <root>/files/72044/72044-1of2.pdf
    static func local(_ path: String) -> URL {
        root.appendingPathComponent(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    static func has(_ path: String) -> Bool { FileManager.default.fileExists(atPath: local(path).path) }

    /// Downloads once, then always reads from disk. Writes via a temp file so a dropped
    /// connection never leaves half a PDF that looks complete.
    @discardableResult
    static func fetch(_ path: String) async throws -> URL {
        let dest = local(path)
        if FileManager.default.fileExists(atPath: dest.path) { return dest }
        let (tmp, resp) = try await API.session.download(from: API.url(path))
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: tmp)
            throw API.Failure(message: "Couldn't download that file.", status: (resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// Box art, covers and anything else small; nil when offline and not saved yet.
    static func image(_ path: String) async -> Data? {
        if let d = try? Data(contentsOf: local(path)) { return d }
        guard let u = try? await fetch(path) else { return nil }
        return try? Data(contentsOf: u)
    }

    /// Forget sets that left the shelf (the server keeps them in its trash).
    static func prune(keeping numbers: Set<String>) {
        let files = root.appendingPathComponent("files")
        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: files.path) else { return }
        for d in dirs where !numbers.contains(d) {
            try? FileManager.default.removeItem(at: files.appendingPathComponent(d))
        }
    }

    static var bytesOnDevice: Int64 {
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey])
        var n: Int64 = 0
        while let u = e?.nextObject() as? URL { n += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return n
    }

    // The last shelf listing, so the app opens offline.
    private static var shelfFile: URL { root.appendingPathComponent("shelf.json") }
    static func saveShelf(_ data: Data) { try? data.write(to: shelfFile, options: .atomic) }
    static func savedShelf() -> Shelf? {
        (try? Data(contentsOf: shelfFile)).flatMap { try? JSONDecoder().decode(Shelf.self, from: $0) }
    }
}

/// Where each builder got to in each booklet. Keyed by builder, so two builders can be
/// halfway through the same manual without losing each other's place.
enum Bookmarks {
    private static let d = UserDefaults.standard

    static func page(_ builder: String, _ pdf: String) -> Int { d.integer(forKey: "page|\(builder)|\(pdf)") }
    static func pages(_ pdf: String) -> Int { d.integer(forKey: "pages|\(pdf)") }

    static func save(_ builder: String, _ pdf: String, page: Int, of pages: Int, set: String) {
        d.set(page, forKey: "page|\(builder)|\(pdf)")
        d.set(pages, forKey: "pages|\(pdf)")
        d.set(pdf, forKey: "last|\(builder)|\(set)")
        d.set(Date().timeIntervalSince1970, forKey: "when|\(builder)|\(set)")
    }

    /// Moves every bookmark from one builder name to another (after a rename).
    static func rename(_ old: String, to new: String) {
        for key in d.dictionaryRepresentation().keys {
            for kind in ["page", "last", "when"] where key.hasPrefix("\(kind)|\(old)|") {
                let rest = key.dropFirst(kind.count + old.count + 2)
                d.set(d.object(forKey: key), forKey: "\(kind)|\(new)|\(rest)")
                d.removeObject(forKey: key)
            }
        }
    }

    /// The booklet this builder last read in a set, and when.
    static func last(_ builder: String, set: String) -> (pdf: String, when: Date)? {
        guard let pdf = d.string(forKey: "last|\(builder)|\(set)") else { return nil }
        return (pdf, Date(timeIntervalSince1970: d.double(forKey: "when|\(builder)|\(set)")))
    }
}
