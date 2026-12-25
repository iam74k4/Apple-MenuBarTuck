import XCTest

final class InkTests: XCTestCase {
    /// 横に色が変わる背景に、四角と、色の付いた丸い印を描く。
    private func shot(ground: [NSColor], shape: NSColor, badge: NSColor?) -> CGImage {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 44, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGradient(colors: ground)!.draw(in: CGRect(x: 0, y: 0, width: 60, height: 44), angle: 0)
        shape.setFill()
        CGRect(x: 10, y: 10, width: 24, height: 24).fill()
        badge?.setFill()
        if badge != nil { NSBezierPath(ovalIn: CGRect(x: 36, y: 6, width: 14, height: 14)).fill() }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.cgImage!
    }
    private func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(deviceRed: r, green: g, blue: b, alpha: 1) }
    private func pixel(_ image: NSImage?, _ x: Int, _ y: Int) -> NSColor? {
        image?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap { NSBitmapImageRep(cgImage: $0).colorAt(x: x, y: y) }
    }

    func testPlainIconHasNoColor() throws {
        let navy = [color(0.15, 0.2, 0.37), color(0.12, 0.17, 0.32)]
        let glyph = try XCTUnwrap(Ink(shot(ground: navy, shape: .white, badge: nil), scale: 2)?.glyph)
        XCTAssertNil(glyph.color)
        XCTAssertTrue(glyph.base.isTemplate)
        XCTAssertEqual(pixel(glyph.base, 20, 20)?.alphaComponent ?? 0, 1, accuracy: 0.03)
        XCTAssertEqual(pixel(glyph.base, 3, 3)?.alphaComponent ?? 1, 0, accuracy: 0.03)
    }
    /// 明るい壁紙の薄い模様（上下の端まで続く帯）は、箱の絵に残さない。
    func testFaintPatternIsNotKept() throws {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 44, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        color(0.76, 0.87, 0.52).setFill()   // 実機で測った色: 明るい緑の地に、少し濃い緑の帯
        CGRect(x: 0, y: 0, width: 60, height: 44).fill()
        color(0.66, 0.77, 0.4).setFill()
        CGRect(x: 42, y: 0, width: 8, height: 44).fill()
        NSColor.black.setFill()
        CGRect(x: 10, y: 10, width: 24, height: 24).fill()
        NSGraphicsContext.restoreGraphicsState()
        let glyph = try XCTUnwrap(Ink(bitmap.cgImage!, scale: 2)?.glyph)
        XCTAssertNil(glyph.color)
        XCTAssertEqual(pixel(glyph.base, 20, 20)?.alphaComponent ?? 0, 1, accuracy: 0.03)
        XCTAssertEqual(pixel(glyph.base, 46, 22)?.alphaComponent ?? 1, 0, accuracy: 0.005)   // 帯の上
        XCTAssertEqual(pixel(glyph.base, 3, 3)?.alphaComponent ?? 1, 0, accuracy: 0.005)
    }
    func testBadgeKeepsItsColor() throws {
        let bars = [([color(0.15, 0.2, 0.37), color(0.12, 0.17, 0.32)], NSColor.white), ([color(0.85, 0.9, 0.95), color(0.95, 0.93, 0.9)], .black)]
        for (ground, shape) in bars {
            for badge in [color(0.91, 0.68, 0.23), color(0.42, 0.72, 0.1), color(0.85, 0.2, 0.2)] {
                let glyph = try XCTUnwrap(Ink(shot(ground: ground, shape: shape, badge: badge), scale: 2)?.glyph)
                XCTAssertEqual(pixel(glyph.base, 20, 20)?.alphaComponent ?? 0, 1, accuracy: 0.03)
                XCTAssertEqual(pixel(glyph.color, 20, 20)?.alphaComponent ?? 1, 0, accuracy: 0.03)
                XCTAssertEqual(pixel(glyph.base, 43, 31)?.alphaComponent ?? 1, 0, accuracy: 0.1)
                let kept = try XCTUnwrap(pixel(glyph.color, 43, 31))
                XCTAssertGreaterThan(kept.alphaComponent, 0.5)
                let turn = abs(kept.hueComponent - badge.hueComponent)
                XCTAssertLessThan(min(turn, 1 - turn), 0.05)   // 色相は輪なので、0 と 1 は同じ赤
            }
        }
    }
}
