import AppKit

/// 「«」を隠して、代わりにクリックを受け取る。macOS が横に広げる代わりに、箱を出す。
final class CoverView: NSView {
    static let margin: CGFloat = 9   // 「«」より、左右にこれだけ広い

    let clicked: (Bool) -> Void
    var open = false { didSet { if open != oldValue { refresh() } } }
    /// アイコンを上に持ってきている間
    var targeted = false { didSet { if targeted != oldValue { refresh() } } }
    /// 「«」を消すための、メニューバーの背景の絵。
    var backdrop: MenuBar.Backdrop? { didSet { patch.contents = backdrop?.image; needsLayout = true } }

    private let ground = CALayer(), patch = CALayer(), glow = CALayer(), arrow = CAShapeLayer()

    init(clicked: @escaping (Bool) -> Void) {
        self.clicked = clicked
        super.init(frame: .zero)
        wantsLayer = true
        // 完全に透明だとクリックが後ろへ抜けるので、まわりは目に見えない濃さで塗る
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        ground.masksToBounds = true
        ground.addSublayer(patch)
        glow.cornerRadius = 12
        glow.opacity = 0
        arrow.fillColor = nil; arrow.lineWidth = 2; arrow.lineCap = .round; arrow.lineJoin = .round
        arrow.path = Mark.path(open: false)
        [ground, glow, arrow].forEach { layer?.addSublayer($0) }
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("しまったアイコンを表示")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let dark = effectiveAppearance.isDark, ink = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.94 : 0.86).cgColor
        // 画面を読む許可がないときは、塗りつぶした地で隠す
        ground.frame = backdrop == nil ? CGRect(x: bounds.midX - 11, y: bounds.midY - 8, width: 22, height: 16)
            : CGRect(x: 0, y: 0, width: bounds.width - 5, height: bounds.height)   // 右どなりのアイコンにはかけない
        ground.cornerRadius = backdrop == nil ? 5 : 0
        ground.backgroundColor = backdrop == nil ? NSColor(white: dark ? 0.2 : 0.9, alpha: 1).cgColor : nil
        ground.mask = backdrop == nil ? nil : Self.band(in: ground.bounds, half: 7)
        glow.frame = CGRect(x: bounds.midX - 16, y: bounds.midY - 12, width: 32, height: 24)
        glow.backgroundColor = ink
        arrow.frame = CGRect(x: bounds.midX - Mark.size.width / 2, y: bounds.midY - Mark.size.height / 2, width: Mark.size.width, height: Mark.size.height)
        arrow.strokeColor = ink
        CATransaction.commit()
        alignBackdrop()
    }
    /// 真ん中の帯だけを残し、上下の端をぼかす。メニューバーの下の縁には、下のウインドウの影がかかっていて、背景の絵と少し違うため。
    static func band(in bounds: CGRect, half: CGFloat) -> CALayer {
        let mask = CAGradientLayer(), fade: CGFloat = 3, middle = bounds.midY
        mask.frame = bounds
        mask.colors = [NSColor.clear, .black, .black, .clear].map(\.cgColor)
        mask.locations = [middle - half - fade, middle - half, middle + half, middle + half + fade].map { NSNumber(value: $0 / max(bounds.height, 1)) }
        return mask
    }
    /// 窓が動いても、背景の絵は画面に止まって見えるようにする。
    func alignBackdrop() {
        guard let backdrop, let window, let top = NSScreen.screens.first?.frame.maxY else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        patch.frame = backdrop.frame(in: window.frame, top: top)
        CATransaction.commit()
    }

    /// 地の明るさと、矢印の向きを、箱の動きに合わせてなめらかに変える。
    private func refresh() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(Mark.duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        glow.opacity = targeted ? 0.32 : open ? 0.18 : 0
        CATransaction.commit()
        let turn = CABasicAnimation(keyPath: "path")
        turn.fromValue = arrow.presentation()?.path ?? arrow.path
        turn.duration = Mark.duration
        turn.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        arrow.path = Mark.path(open: open)
        arrow.add(turn, forKey: "turn")
    }

    override func viewDidChangeEffectiveAppearance() { needsLayout = true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked(event.modifierFlags.contains(.control)) }
    override func rightMouseDown(with event: NSEvent) { clicked(true) }
    override func accessibilityPerformPress() -> Bool { clicked(false); return true }
    override func accessibilityPerformShowMenu() -> Bool { clicked(true); return true }
}

/// 「⌄」。隣のアイコンと同じ、地のない1色の記号。
enum Mark {
    static let size = CGSize(width: 12, height: 6), duration = 0.18

    static func path(open: Bool) -> CGPath {
        let path = CGMutablePath(), ends = open ? 0 : size.height
        path.move(to: CGPoint(x: 0, y: ends))
        path.addLine(to: CGPoint(x: size.width / 2, y: size.height - ends))
        path.addLine(to: CGPoint(x: size.width, y: ends))
        return path
    }
    /// 「«」がないときに、区切り自身に出す絵。
    static func image() -> NSImage {
        let image = NSImage(size: CGSize(width: size.width + 4, height: size.height + 4), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: 2, y: 2)
            context.addPath(path(open: false))
            context.setLineWidth(2); context.setLineCap(.round); context.setLineJoin(.round)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

extension NSAppearance { var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua } }
