import Foundation

/// The shelf's JSON API (see the repo README's API table). LAN-only: brick.highpine.tech
/// resolves to the proxy on the home network, so the iPad needs Local Network permission.
enum API {
    static let base = URL(string: "https://brick.highpine.tech")!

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

    /// Add a set from an upload-only brand (COBI, CaDA, Mould King, Nifeliz) by
    /// attaching its manual PDF. The server keys it BRAND-code and returns the set.
    @discardableResult
    static func uploadSet(brand: String, number: String, name: String, owners: [String], pdf: Data) async throws -> BrickSet {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        func part(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        part("brand", brand); part("number", number); part("name", name); part("owners", owners.joined(separator: ","))
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"manual.pdf\"\r\nContent-Type: application/pdf\r\n\r\n".data(using: .utf8)!)
        body.append(pdf)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var req = URLRequest(url: url("/api/sets/upload"))
        req.httpMethod = "POST"
        req.timeoutInterval = 120   // a big manual over LAN can take longer than the default 15s
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let token = Keychain.token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, resp) = try await session.upload(for: req, from: body)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard 200..<300 ~= status else {
            let msg = (try? JSONDecoder().decode(Detail.self, from: data))?.detail
            throw Failure(message: msg ?? "The shelf answered \(status).", status: status)
        }
        return try JSONDecoder().decode(BrickSet.self, from: data)
    }

    // MARK: builders

    static func owners() async throws -> [String] { try await get("/api/owners", as: OwnersResp.self).owners }
    static func addOwner(_ name: String) async throws -> [String] {
        let r: OwnersResp = try await send("POST", "/api/owners", json: ["name": name]); return r.owners
    }
    static func renameOwner(_ old: String, to name: String) async throws -> [String] {
        let r: OwnersResp = try await send("PUT", "/api/owners/\(enc(old))", json: ["name": name]); return r.owners
    }
    static func removeOwner(_ name: String) async throws -> [String] {
        let r: OwnersResp = try await send("DELETE", "/api/owners/\(enc(name))"); return r.owners
    }
    private static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }
    private struct OwnersResp: Decodable { let owners: [String] }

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
