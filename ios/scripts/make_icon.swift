// Draws the app icon: the site's brick mark (static/brick.svg) on LEGO-box yellow.
//   swift scripts/make_icon.swift BrickShelf/Assets.xcassets/AppIcon.appiconset/icon-1024.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: 1)
}
ctx.setFillColor(color(0xffcf00)); ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
// SVG units (64 box, y down) → a 760 px mark, centred.
let k: CGFloat = 760 / 64, ox: CGFloat = (1024 - 760) / 2, oy: CGFloat = (1024 - 760) / 2 + 20
func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ rad: CGFloat, _ c: UInt32) {
    let rect = CGRect(x: ox + x * k, y: CGFloat(size) - (oy + (y + h) * k), width: w * k, height: h * k)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: rad * k, cornerHeight: rad * k, transform: nil))
    ctx.setFillColor(color(c)); ctx.fillPath()
}
r(4, 22, 56, 36, 5, 0xc8102e); r(10, 10, 16, 14, 4, 0xc8102e); r(38, 10, 16, 14, 4, 0xc8102e)
r(10, 10, 16, 5, 2.5, 0xe8455e); r(38, 10, 16, 5, 2.5, 0xe8455e); r(4, 22, 56, 6, 3, 0xe8455e)
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
precondition(CGImageDestinationFinalize(dest))
