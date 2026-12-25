import AppKit

/// 箱に並べる絵。base の白い部分は箱に合わせて塗り、色の付いた部分（在席の印など）は、その上に元の色で重ねる。
struct Glyph {
    let base: NSImage
    var color: NSImage?

    /// 箱の中での大きさ。メニューバーから撮った絵はそのまま、アプリのロゴや幅広のものは 22pt に収める。
    var size: CGSize {
        if base.isTemplate, base.size.width <= Layout.cell { return base.size }
        let scale = 22 / max(base.size.width, base.size.height, 1)
        return CGSize(width: base.size.width * scale, height: base.size.height * scale)
    }

    /// base を1色で塗って、1枚にしたもの。大きさは、箱の中と同じ。
    func image(tint: NSColor) -> NSImage {
        NSImage(size: size, flipped: false) { area in
            base.draw(in: area)
            if base.isTemplate { tint.set(); area.fill(using: .sourceAtop) }
            color?.draw(in: area)
            return true
        }
    }
}

/// メニューバーを撮った絵から、背景を除いたもの。左右の端の色から背景を見積もる。
struct Ink {
    private typealias Color = SIMD3<Float>
    private let width: Int, height: Int, scale: CGFloat
    private let paint: [Color], ground: [Color]   // 写っている色と、その場所の背景
    private var depth: [Float]    // 背景との差
    private var chroma: [Float]   // 白や黒ではなく、色が付いていれば 1
    private var floor: Float = 0.06   // これより薄いものは、背景とみなす

    init?(_ image: CGImage, scale: CGFloat) {
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard w > 2, h > 3, let ctx = Self.context(&px, w, h) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let paint = (0..<w * h).map { Color(Float(px[$0 * 4]), Float(px[$0 * 4 + 1]), Float(px[$0 * 4 + 2])) / 255 }
        var ground = paint
        for y in 0..<h {
            let left = paint[y * w], right = paint[y * w + w - 1]
            for x in 0..<w { ground[y * w + x] = left + (right - left) * (Float(x) / Float(w - 1)) }
        }
        // 上下の端は、いつもは何も描かれていない。そこに模様があるのは、macOS がアイコンの後ろに壁紙をそのまま出しているとき。
        // 端にある色はどれも背景とみなして、そのどれとも違うところだけを残す
        let edge = [0, 1, h - 2, h - 1].flatMap { y in (0..<w).map { y * w + $0 } }
        if edge.reduce(0, { $0 + abs(Self.light(paint[$1]) - Self.light(ground[$1])) }) / Float(edge.count) > 0.05 {
            let colors = edge.map { paint[$0] }
            for i in ground.indices { ground[i] = colors.min { Self.length($0 - paint[i]) < Self.length($1 - paint[i]) }! }
            floor = 0.5
        }
        depth = []
        chroma = []
        for (c, g) in zip(paint, ground) {
            let change = c - g
            /// 背景から白（黒）へ向かう色からの、ずれ
            func drift(to end: Color) -> Float {
                let way = end - g
                return Self.length(change - way * ((change * way).sum() / max((way * way).sum(), 0.01)))
            }
            let tone = max(0, min(1, (min(drift(to: .one), drift(to: .zero)) - 0.12) / 0.12))
            let plain = floor > 0.06 ? Self.length(change) / 1.73 : abs(Self.light(change))
            chroma.append(tone)
            depth.append(plain + (max(plain, Self.length(change) / 1.2) - plain) * tone)
        }
        (width, height, self.scale, self.paint, self.ground) = (w, h, scale, paint, ground)
    }

    /// 違う場所で撮ったものと比べて、どちらにもあるところだけを残す。
    func common(with other: Ink) -> Ink {
        guard other.width == width, other.height == height, floor == other.floor else { return floor <= other.floor ? self : other }
        var result = self
        for i in depth.indices {
            result.depth[i] = min(depth[i], other.depth[i])
            result.chroma[i] = min(chroma[i], other.chroma[i])
        }
        return result
    }

    /// 上下の端は、いつもは何も描かれていない。そこに残っている濃さは、壁紙の薄い模様。
    private var noise: Float {
        [0, 1, height - 2, height - 1].reduce(0) { most, y in (0..<width).reduce(most) { max($0, depth[y * width + $1]) } }
    }
    /// これより薄いものは、背景とみなす。模様が写っていれば、その濃さの分だけ上げる。
    /// 端の濃さがアイコンと変わらないときは、アイコンが端まで届いているだけなので、上げない。
    private func cut(peak: Float) -> Float {
        let part = noise / peak
        return part < 0.5 ? max(floor, min(0.6, part * 1.5)) : floor
    }

    /// 何も写っていなければ nil。
    var glyph: Glyph? {
        let columns = (0..<width).map { x in (0..<height).reduce(0) { max($0, depth[$1 * width + x]) } }
        guard let strongest = columns.max(), strongest > 0.12 else { return nil }
        // 箱の1マスより幅広のものは、余白を切る。「絵＋数字」なら、左の絵だけにする（数字は変わるので、写しても古くなる）
        var range = 0..<width
        if CGFloat(width) / scale > Layout.cell {
            range = Layout.firstPart(ink: columns.map { $0 > strongest * max(0.24, cut(peak: strongest)) }, minWidth: Int(10 * scale), gap: Int(2 * scale)) ?? range
        }
        let spots = (0..<height).flatMap { y in range.map { y * width + $0 } }
        // 残した部分の中で、いちばん濃いところを基準にする。白い部分があれば、それに合わせる
        let deepest = columns[range].max() ?? strongest, white = spots.reduce(0) { chroma[$1] == 0 ? max($0, depth[$1]) : $0 }
        let peak = white > deepest * 0.6 ? white : deepest, floor = cut(peak: peak)
        let cover = spots.map { max(0, min(1, (depth[$0] / peak - floor) / (0.96 - floor))) }
        // 白い部分と色の付いた部分の広さを比べる。ほとんどに色が付いていれば、白や黒のところも含めて1枚の絵とみなす
        var plain: Float = 0, colored: Float = 0, sign: Float = 0
        for (i, a) in zip(spots, cover) where a > 0.3 {
            if chroma[i] > 0.5 { colored += a } else { plain += a; sign += a * Self.light(paint[i] - ground[i]) }
        }
        let isPicture = colored > plain, hasColor = colored > Float(3 * scale * scale)

        var base = [UInt8](repeating: 0, count: spots.count * 4), color = base
        for (n, (i, a)) in zip(spots, cover).enumerated() {
            var part: Float = 0
            if hasColor {   // アイコンの地と逆の明るさのところ（星の目など）も、元の色で描く
                part = isPicture || (a > 0.15 && Self.light(paint[i] - ground[i]) * sign < 0) ? 1 : chroma[i]
            }
            base[n * 4 + 3] = UInt8(a * (1 - part) * 255)
            guard a * part > 0 else { continue }
            let pure = self.floor > 0.06 ? paint[i] : ground[i] + (paint[i] - ground[i]) / a   // 縁に混ざった背景の色を除く
            let c = pure.clamped(lowerBound: .zero, upperBound: .one) * (a * part) * 255
            (color[n * 4], color[n * 4 + 1], color[n * 4 + 2], color[n * 4 + 3]) = (UInt8(c.x), UInt8(c.y), UInt8(c.z), UInt8(a * part * 255))
        }
        func image(_ px: inout [UInt8]) -> NSImage? {
            Self.context(&px, range.count, height)?.makeImage().map {
                NSImage(cgImage: $0, size: CGSize(width: CGFloat(range.count) / scale, height: CGFloat(height) / scale))
            }
        }
        guard let shape = image(&base) else { return nil }
        shape.isTemplate = true
        return Glyph(base: shape, color: hasColor ? image(&color) : nil)
    }

    private static func light(_ c: Color) -> Float { 0.3 * c.x + 0.59 * c.y + 0.11 * c.z }
    private static func length(_ c: Color) -> Float { (c * c).sum().squareRoot() }
    private static func context(_ px: inout [UInt8], _ w: Int, _ h: Int) -> CGContext? {
        CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
