import SwiftUI
import UIKit

/// The website's palette (legoshelf/static/style.css): a baseplate-grey ground, brick red
/// for action, LEGO-box yellow for the owner chips. Each colour has its dark-mode twin.
enum Theme {
    static let ground = adaptive(light: 0xeef0f3, dark: 0x14161a)
    static let panel = adaptive(light: 0xffffff, dark: 0x1d2026)
    static let tile = adaptive(light: 0xf7f8fa, dark: 0x262a31)
    static let ink = adaptive(light: 0x1b1d22, dark: 0xeceef2)
    static let ink2 = adaptive(light: 0x555a66, dark: 0xa3a9b6)
    static let line = adaptive(light: 0xd9dde4, dark: 0x333842)
    static let brick = adaptive(light: 0xc8102e, dark: 0xe2334d)
    static let yellow = adaptive(light: 0xffcf00, dark: 0xf5c400)
    static let yellowInk = Color(hex: 0x2a2100)
    static let bad = adaptive(light: 0xa3122a, dark: 0xff7085)
    static let busy = adaptive(light: 0x1f5fbf, dark: 0x7fb0ff)
    static let mega = Color(hex: 0xf26a1b)

    // The website's faces, bundled (OFL, in Fonts/): Fredoka for display, Nunito Sans for text.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .custom(fredoka(weight), fixedSize: size)
    }

    /// Nunito Sans at a system text style's size, scaling with Dynamic Type.
    static func text(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> Font {
        let (size, w): (CGFloat, Font.Weight) = switch style {
            case .largeTitle: (34, .regular)
            case .title: (28, .regular)
            case .title2: (22, .regular)
            case .title3: (20, .regular)
            case .headline: (17, .bold)
            case .callout: (16, .regular)
            case .subheadline: (15, .regular)
            case .footnote: (13, .regular)
            case .caption: (12, .regular)
            case .caption2: (11, .regular)
            default: (17, .regular)
        }
        return .custom(nunito(weight ?? w), size: size, relativeTo: style)
    }

    static func fredoka(_ w: Font.Weight) -> String {
        switch w {
        case .bold, .heavy, .black: "Fredoka-Bold"
        case .semibold: "Fredoka-SemiBold"
        default: "Fredoka-Medium"
        }
    }

    static func nunito(_ w: Font.Weight) -> String {
        switch w {
        case .heavy, .black: "NunitoSans-ExtraBold"
        case .bold: "NunitoSans-Bold"
        case .semibold, .medium: "NunitoSans-SemiBold"
        default: "NunitoSans-Regular"
        }
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

/// The site's brick mark (static/brick.svg), drawn rather than shipped as an image.
struct BrickMark: View {
    var size: CGFloat = 30
    var body: some View {
        Canvas { ctx, sz in
            let k = sz.width / 64
            func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat, _ c: Color) {
                ctx.fill(Path(roundedRect: CGRect(x: x * k, y: y * k, width: w * k, height: h * k),
                              cornerRadius: rad * k), with: .color(c))
            }
            let red = Color(hex: 0xc8102e), shine = Color(hex: 0xe8455e)
            r(4, 22, 56, 36, 5, red); r(10, 10, 16, 14, 4, red); r(38, 10, 16, 14, 4, red)
            r(10, 10, 16, 5, 2.5, shine); r(38, 10, 16, 5, 2.5, shine); r(4, 22, 56, 6, 3, shine)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Red LEGO square or the Mega Bloks logo, as on the website's cards.
/// The theme's wordmark (Assets: Themes/<name>), on the card itself. Colourful logos draw as
/// they are; flat white ones are template images, tinted the text colour so they read in
/// light and dark. Themes without a logo ("Other") draw nothing.
struct ThemeBadge: View {
    let theme: String
    var height: CGFloat = 22

    static func asset(_ theme: String) -> String? {
        let slug = theme.folding(options: .diacriticInsensitive, locale: nil).lowercased().filter(\.isLetter)
        let name = "Themes/\(slug)"
        return UIImage(named: name) == nil ? nil : name
    }

    var body: some View {
        if let name = Self.asset(theme) {
            // Wide wordmarks (Technic, Creator) shrink to fit rather than crowd the card.
            Image(name).resizable().scaledToFit()
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: height * 3.4, maxHeight: height * 1.3)
                .accessibilityLabel(theme)
        } else if !theme.isEmpty && theme != "Other" {
            // No bundled logo for this line (e.g. Botanicals) — show its name as a
            // subtle outlined wordmark so every set still shows which line it's from.
            Text(theme.uppercased())
                .font(.system(size: height * 0.4, weight: .bold)).tracking(0.3)
                .lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(Theme.ink2)
                .padding(.horizontal, height * 0.34)
                .frame(height: height)
                .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 1))
                .accessibilityLabel(theme)
        }
    }
}

struct BrandBadge: View {
    let brand: String?
    var height: CGFloat = 22
    var body: some View {
        Group {
            switch brand {
            case "MEGA":
                Image("MegaLogo").resizable().scaledToFit()
            case "BRICK_SHOP":
                // Mattel Brick Shop's own lockup (black card, red seal). Self-contained,
                // so it reads on both the light and dark card backgrounds.
                Image("BrickShopLogo").resizable().scaledToFit()
            case "COBI":
                Image("CobiLogo").resizable().scaledToFit()
            case "CADA":
                Image("CadaLogo").resizable().scaledToFit()
            case "NIFELIZ":
                // single-colour wordmark → template, tinted to ink so it reads on both themes
                Image("NifelizLogo").resizable().scaledToFit().foregroundStyle(Theme.ink)
            case "MOULD_KING":
                // red square lockup, self-contained so it reads on both card backgrounds
                Image("MouldKingLogo").resizable().scaledToFit()
            case nil, "LEGO":
                ZStack {
                    RoundedRectangle(cornerRadius: height * 0.1).fill(Color(hex: 0xe3000b))
                    RoundedRectangle(cornerRadius: height * 0.07)
                        .strokeBorder(Color(hex: 0xffd500), lineWidth: height * 0.05).padding(height * 0.06)
                    Text("LEGO").font(.system(size: height * 0.3, weight: .black)).foregroundStyle(.white)
                        .rotationEffect(.degrees(-8))
                }
                .aspectRatio(1, contentMode: .fit)
            default:
                // No logo assets for the other brands; a colored wordmark keeps each
                // one recognisable and clearly distinct from LEGO/MEGA.
                let a = Self.accent(brand)
                Text(Brand.label(brand).uppercased())
                    .font(.system(size: height * 0.42, weight: .heavy)).tracking(0.3)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(.white)
                    .padding(.horizontal, height * 0.32)
                    .frame(maxHeight: .infinity)
                    .background(a.bg, in: Capsule())
                    .overlay(Capsule().strokeBorder(a.ring, lineWidth: max(1, height * 0.05)))
            }
        }
        .frame(height: height)
        .accessibilityLabel(Brand.label(brand))
    }

    /// Fill + ring colour per brand, roughly matching each maker's packaging.
    private static func accent(_ brand: String?) -> (bg: Color, ring: Color) {
        switch brand {
        case "BRICK_SHOP": return (Color(hex: 0x17181c), Color(hex: 0xf26a21))  // black / orange
        case "COBI":       return (Color(hex: 0x0b2b53), Color(hex: 0x9fb2c9))  // navy
        case "CADA":       return (Color(hex: 0x1a1a1a), Color(hex: 0xd11f26))  // black / red
        case "MOULD_KING": return (Color(hex: 0x14110c), Color(hex: 0xd8a63a))  // black / gold
        case "NIFELIZ":    return (Color(hex: 0x1a1414), Color(hex: 0xd11f26))  // black / red
        default:           return (Color(hex: 0x17181c), Color(hex: 0x888888))
        }
    }
}

/// A yellow owner chip; `selected` false draws it outlined, for pickers.
struct OwnerChip: View {
    let name: String
    var selected = true
    var big = false
    var body: some View {
        Text(name)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)   // never wrap a name ("Abb y")
            .font(Theme.display(big ? 18 : 13))
            .padding(.horizontal, big ? 16 : 9).padding(.vertical, big ? 9 : 4)
            .foregroundStyle(selected ? Theme.yellowInk : Theme.ink)
            .background(selected ? Theme.yellow : Theme.tile, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? .clear : Theme.line, lineWidth: 2))
    }
}

/// Lays subviews left-to-right and wraps to the next line when the next one
/// won't fit — so a row of owner chips never overflows a narrow card (e.g. the
/// Duo's closed single-pane). Height grows with the number of lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, lineW: CGFloat = 0
        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { lineW = max(lineW, x - spacing); x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        lineW = max(lineW, x - spacing)
        return CGSize(width: maxW.isFinite ? maxW : max(lineW, 0), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxW = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for sv in subviews {
            let s = sv.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            sv.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading, proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// A theme filter chip: brick red when picked, outlined otherwise.
struct ThemeChip: View {
    let name: String
    let count: Int?
    let selected: Bool
    var body: some View {
        HStack(spacing: 6) {
            Text(name)
            if let count { Text("\(count)").opacity(0.7) }
        }
        .font(Theme.display(15))
        .padding(.horizontal, 13).padding(.vertical, 7)
        .foregroundStyle(selected ? .white : Theme.ink)
        .background(selected ? Theme.brick : Theme.tile, in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? .clear : Theme.line, lineWidth: 2))
    }
}

/// An image from the shelf, kept on the device after the first load.
struct ShelfImage: View {
    let path: String?
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                BrickMark(size: 40).opacity(0.25)
            }
        }
        .task(id: path) {
            guard let path else { return }
            if let d = await Library.image(path) { image = UIImage(data: d) }
        }
    }
}
