import Foundation

/// The brands the shelf knows, in display order. LEGO and MEGA/Brick Shop fetch
/// their own manuals; `uploadBrands` have no online source, so a set is added by
/// uploading its PDF with the brand chosen by hand.
enum Brand {
    static let order = ["LEGO", "MEGA", "BRICK_SHOP", "COBI", "CADA", "MOULD_KING", "NIFELIZ"]
    static let uploadBrands = ["COBI", "CADA", "MOULD_KING", "NIFELIZ"]
    private static let labels = ["LEGO": "LEGO", "MEGA": "MEGA", "BRICK_SHOP": "Brick Shop",
                                 "COBI": "COBI", "CADA": "CaDA", "MOULD_KING": "Mould King", "NIFELIZ": "Nifeliz"]
    static func label(_ brand: String?) -> String { labels[brand ?? "LEGO"] ?? (brand ?? "LEGO") }
    /// The brand-filter tag ("lego" / "mega" / "brickshop" / "cobi" / …).
    static func tag(_ brand: String?) -> String { (brand ?? "LEGO").lowercased().replacingOccurrences(of: "_", with: "") }
}

// Mirrors of the shelf's JSON (legoshelf/main.py `public()`). Paths such as `image` and
// `pdf` are site-relative ("/files/72044/box.png"); `API.url(_:)` makes them absolute.

struct Booklet: Codable, Hashable, Identifiable {
    let label: String
    let pdf: String
    let cover: String?
    let size: Int?
    /// LEGO's extra "info" booklets (stickers, inventories), not building steps.
    let info: Bool?
    var id: String { pdf }
}

struct BrickSet: Codable, Hashable, Identifiable {
    let number: String      // the key, e.g. "LG-40108" (routing/identity)
    let code: String?       // the bare code shown to people, e.g. "40108"
    let name: String
    let owners: [String]
    let brand: String?
    let status: String
    let error: String?
    let theme: String?

    /// Brickset's theme without trademark marks, so LEGO "Pokémon™" and MEGA "Pokémon" match.
    var themeName: String {
        let t = (theme ?? "").withoutMarks
        return t.isEmpty ? "Other" : t
    }
    let year: String?
    let age: String?
    let pieces: Int?
    let image: String?
    let booklets: [Booklet]
    let added: Int?
    var id: String { number }

    var isMega: Bool { brand == "MEGA" }
    var isBrickShop: Bool { brand == "BRICK_SHOP" }
    var brandLabel: String { Brand.label(brand) }
    /// Matches the brand filter tags ("lego" / "mega" / "brickshop" / …).
    var brandTag: String { Brand.tag(brand) }
    var isReady: Bool { status == "ready" }
    var isDownloading: Bool { status == "downloading" }
    var isFailed: Bool { status == "failed" }
    /// The building-step booklets; info booklets go last.
    var books: [Booklet] { booklets.filter { $0.info != true } + booklets.filter { $0.info == true } }
    /// Name as shown: Mattel support-site sets can arrive without one until a grown-up names them.
    /// The set's own number as people know it (bare code), not the internal key.
    var displayNumber: String { code ?? number }
    var title: String { name.isEmpty ? "\(fallbackNoun) \(displayNumber)" : name.withoutMarks }
    private var fallbackNoun: String { (brand == nil || brand == "LEGO") ? "Set" : brandLabel }

    var facts: String {
        var bits: [String] = []
        if let year { bits.append(year) }
        if let pieces, pieces > 0 { bits.append("\(pieces) pieces") }
        if let age, !age.isEmpty { bits.append("Ages \(age)") }
        if let theme, !theme.isEmpty { bits.append(theme) }
        return bits.joined(separator: " · ")
    }

    enum CodingKeys: String, CodingKey {
        case number, code, name, owners, brand, status, error, theme, year, age, pieces, image, booklets, added
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        number = try c.decode(String.self, forKey: .number)
        code = try c.decodeIfPresent(String.self, forKey: .code)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        owners = try c.decodeIfPresent([String].self, forKey: .owners) ?? []
        brand = try c.decodeIfPresent(String.self, forKey: .brand)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "ready"
        error = try c.decodeIfPresent(String.self, forKey: .error)
        theme = try c.decodeIfPresent(String.self, forKey: .theme)
        year = try c.flexibleString(.year)
        age = try c.flexibleString(.age)
        pieces = try? c.decodeIfPresent(Int.self, forKey: .pieces)
        image = try c.decodeIfPresent(String.self, forKey: .image)
        booklets = try c.decodeIfPresent([Booklet].self, forKey: .booklets) ?? []
        added = try? c.decodeIfPresent(Int.self, forKey: .added)
    }
}

struct Shelf: Codable {
    let owners: [String]
    let sets: [BrickSet]
}

/// One row of the grown-ups' online search (Brickset for LEGO, Mattel's list for MEGA).
struct SearchHit: Codable, Identifiable, Hashable {
    let number: String
    let name: String
    let theme: String?
    let year: String?
    let image: String?
    let brand: String?
    let onShelf: Bool
    var id: String { number }

    enum CodingKeys: String, CodingKey {
        case number, name, theme, year, image, brand
        case onShelf = "on_shelf"
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        number = try c.decode(String.self, forKey: .number)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        theme = try c.decodeIfPresent(String.self, forKey: .theme)
        year = try c.flexibleString(.year)
        image = try c.decodeIfPresent(String.self, forKey: .image)
        brand = try c.decodeIfPresent(String.self, forKey: .brand)
        onShelf = try c.decodeIfPresent(Bool.self, forKey: .onShelf) ?? false
    }
}

extension KeyedDecodingContainer {
    /// Years and ages arrive as strings from lego.com and could be numbers elsewhere.
    func flexibleString(_ key: Key) throws -> String? {
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let n = try? decodeIfPresent(Int.self, forKey: key) { return String(n) }
        return nil
    }
}

/// What a typed or scanned query is, decided the same way the server does.
enum QueryKind {
    case setNumber, barcode, megaCode, name

    init(_ raw: String) {
        let q = raw.filter { !$0.isWhitespace }
        if q.range(of: #"^[A-Za-z]{3}\d{2}$"#, options: .regularExpression) != nil { self = .megaCode }
        else if q.range(of: #"^\d{12,13}$"#, options: .regularExpression) != nil { self = .barcode }
        else if q.range(of: #"^\d{3,7}(-\d{1,2})?$"#, options: .regularExpression) != nil { self = .setNumber }
        else { self = .name }
    }
}

extension String {
    /// Brickset names carry ™ and ® everywhere; the kids don't need them.
    var withoutMarks: String {
        replacingOccurrences(of: "™", with: "").replacingOccurrences(of: "®", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
