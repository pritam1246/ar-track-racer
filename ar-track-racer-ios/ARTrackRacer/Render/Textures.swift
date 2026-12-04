import CoreGraphics
import CoreText
import Foundation

/// All textures are drawn in code (no image files), like the canvas textures in the web version.
enum Tex {
    static func image(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)      // top-left origin, like a canvas
        draw(ctx)
        return ctx.makeImage()!
    }
    static func c(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
    }

    static func road() -> CGImage {
        image(256, 512) { g in
            g.setFillColor(c(0x2a2d33)); g.fill(CGRect(x: 0, y: 0, width: 256, height: 512))
            for _ in 0..<7000 {
                let v = CGFloat.random(in: 0.12...0.22)
                g.setFillColor(CGColor(srgbRed: v, green: v, blue: v + 0.01, alpha: 1))
                g.fill(CGRect(x: Int.random(in: 0..<256), y: Int.random(in: 0..<512), width: 2, height: 2))
            }
            g.setFillColor(c(0xeef1f5)); g.fill(CGRect(x: 10, y: 0, width: 9, height: 512)); g.fill(CGRect(x: 237, y: 0, width: 9, height: 512))
            g.setFillColor(c(0xffd24a)); g.fill(CGRect(x: 123, y: 0, width: 10, height: 256))
        }
    }
    static func curb() -> CGImage {
        image(32, 64) { g in
            g.setFillColor(c(0xe8352b)); g.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
            g.setFillColor(c(0xf5f5f5)); g.fill(CGRect(x: 0, y: 32, width: 32, height: 32))
        }
    }
    static func checker() -> CGImage {
        image(256, 64) { g in
            for y in 0..<2 { for x in 0..<8 {
                g.setFillColor(c((x + y) % 2 == 1 ? 0x111111 : 0xfafafa)); g.fill(CGRect(x: x * 32, y: y * 32, width: 32, height: 32))
            } }
        }
    }
    static func banner(_ text: String, bg: UInt32 = 0xd61f2c) -> CGImage {
        image(512, 96) { g in
            let s = 16
            for y in 0..<(96 / s) { for x in 0..<(512 / s) where y == 0 || y == 96 / s - 1 {
                g.setFillColor(c((x + y) % 2 == 1 ? 0x111111 : 0xfafafa)); g.fill(CGRect(x: x * s, y: y * s, width: s, height: s))
            } }
            g.setFillColor(c(bg)); g.fill(CGRect(x: 0, y: s, width: 512, height: 96 - 2 * s))
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 44, nil)
            let attr = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): c(0xffffff)])
            let line = CTLineCreateWithAttributedString(attr)
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            g.saveGState()
            g.textMatrix = CGAffineTransform(scaleX: 1, y: -1)      // undo the canvas flip for text
            g.textPosition = CGPoint(x: (512 - width) / 2, y: 64)
            CTLineDraw(line, g)
            g.restoreGState()
        }
    }
    static func boost() -> CGImage {
        image(128, 256) { g in
            g.setFillColor(c(0x05283a)); g.fill(CGRect(x: 0, y: 0, width: 128, height: 256))
            g.setStrokeColor(c(0x35d0ff)); g.setLineWidth(16); g.setLineCap(.round); g.setLineJoin(.round)
            for k in 0..<2 {
                let oy = CGFloat(k * 128 + 24)
                g.move(to: CGPoint(x: 22, y: oy)); g.addLine(to: CGPoint(x: 64, y: oy + 62)); g.addLine(to: CGPoint(x: 106, y: oy)); g.strokePath()
            }
        }
    }
    static func stripes(_ a: UInt32, _ b: UInt32) -> CGImage {
        image(64, 64) { g in
            g.setFillColor(c(a)); g.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            g.setFillColor(c(b))
            for i in -2..<4 {
                let x = CGFloat(i * 32)
                g.move(to: CGPoint(x: x, y: 0)); g.addLine(to: CGPoint(x: x + 16, y: 0)); g.addLine(to: CGPoint(x: x + 80, y: 64)); g.addLine(to: CGPoint(x: x + 64, y: 64)); g.fillPath()
            }
        }
    }
    static func cross() -> CGImage {
        image(64, 64) { g in
            g.setFillColor(c(0x21b35c)); g.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            g.setFillColor(c(0xffffff)); g.fill(CGRect(x: 24, y: 10, width: 16, height: 44)); g.fill(CGRect(x: 10, y: 24, width: 44, height: 16))
        }
    }
}
