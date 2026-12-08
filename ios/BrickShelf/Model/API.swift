import Foundation

/// The shelf's JSON API (see the repo README's API table). Point `base` at your own server
/// resolves to the proxy on the home network, so the iPad needs Local Network permission.
enum API {
    static let base = URL(string: "https://brickshelf.example.com")!   // <- change to your server

    struct Failure: LocalizedError {
        let message: String
        let status: Int
        var errorDescription: String? { message }
        var isForbidden: Bool { status == 401 || status == 403 }
    }

    static func url(_ path: String) -> URL {
        URL(string: path, relativeTo: base)!.absoluteURL
    }

    static func shelf() async throws -> Shelf { try await get("/api/sets") }
    static func isAdmin() async throws -> Bool { try await get("/api/me", as: Me.self).admin }

    /// Swaps the PIN for a long-lived token the app keeps in the keychain.
    static func unlock(pin: String) async throws -> String {
        let r: Unlock = try await send("POST", "/api/admin/unlock", json: ["pin": pin])
        return r.token
    }

    static func search(_ q: String) async throws -> [SearchHit] {
        var c = URLComponents(string: "/api/search")!
        c.queryItems = [URLQueryItem(name: "q", value: q)]
        return try await get(c.string!, as: Results.self).results
    }

    /// Set number, barcode or MEGA code; the server fetches the manuals in the background.
    @discardableResult
    static func add(_ query: String, owners: [String], name: String = "") async throws -> Added {
        try await send("POST", "/api/sets", json: AddBody(query: query, owners: owners, name: name))
    }

    static func retry(_ number: String) async throws {
        let _: Ignored = try await send("POST", "/api/sets/\(number)/retry")
    }
    static func setOwners(_ number: String, _ owners: [String]) async throws {
        let _: Ignored = try await send("PUT", "/api/sets/\(number)/owners", json: ["owners": owners])
    }
    static func rename(_ number: String, to name: String) async throws {
        let _: Ignored = try await send("PUT", "/api/sets/\(number)/name", json: ["name": name])
    }
    static func remove(_ number: String) async throws {
        let _: Ignored = try await send("DELETE", "/api/sets/\(number)")
    }

    // Builders (grown-ups settings). Names go in the path, so they're percent-encoded.
    private static func builderPath(_ name: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#")
        return "/api/owners/" + (name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name)
    }
    static func addBuilder(_ name: String) async throws {
        let _: Ignored = try await send("POST", "/api/owners", json: ["name": name])
    }
    static func renameBuilder(_ old: String, to new: String) async throws {
        let _: Ignored = try await send("PUT", builderPath(old), json: ["name": new])
    }
    static func removeBuilder(_ name: String) async throws {
        let _: Ignored = try await send("DELETE", builderPath(name))
    }

    // MARK: plumbing

    struct Added: Decodable { let already: Bool; let set: BrickSet }
    private struct Me: Decodable { let admin: Bool }
    private struct Unlock: Decodable { let token: String }
    private struct Results: Decodable { let results: [SearchHit] }
    private struct Ignored: Decodable {}
    private struct AddBody: Encodable { let query: String; let owners: [String]; let name: String }
    private struct Detail: Decodable { let detail: String }

    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 15
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    private static func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
        try await send("GET", path)
    }

    private static func send<T: Decodable>(_ method: String, _ path: String) async throws -> T {
        try await send(method, path, body: nil)
    }

    private static func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, json: B) async throws -> T {
        try await send(method, path, body: try JSONEncoder().encode(json))
    }

    private static func send<T: Decodable>(_ method: String, _ path: String, body: Data?) async throws -> T {
        var req = URLRequest(url: url(path))
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let token = Keychain.token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard 200..<300 ~= status else {
            // FastAPI errors are {"detail": "…"}, written to be read by a person.
            let msg = (try? JSONDecoder().decode(Detail.self, from: data))?.detail
            throw Failure(message: msg ?? "The shelf answered \(status).", status: status)
        }
        if T.self == Ignored.self { return Ignored() as! T }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
