import AppKit

/// 標準の「«」の上に重ねる、目に見えないボタン。macOS が横に広げる代わりに、箱を出す。
/// ふだんは「«」に何も描き足さない。アイコンを持ってきたときは後ろを薄く光らせ、箱が開いている間だけ、矢印を箱のある下へ向ける。
final class ButtonView: NSView {
    static let margin: CGFloat = 9   // 「«」より、左右にこれだけ広い
    private static let lit: Float = 0.17

    let clicked: (Bool) -> Void
    var open = false { didSet { if open != oldValue { refresh(); turn() } } }
    /// アイコンを上に持ってきている間
    var targeted = false { didSet { if targeted != oldValue { refresh() } } }

    private let glow = CALayer()
    /// 開いている間「«」を隠すすりガラスと、下を向く矢印。後ろの色は macOS が合わせるので、画面を撮らなくてよい（撮ると、撮影の印が出て時計がずれる）
    private let frost = NSVisualEffectView(), light = CALayer(), arrow = CALayer()

    init(clicked: @escaping (Bool) -> Void) {
        self.clicked = clicked
        super.init(frame: .zero)
        wantsLayer = true
        // 完全に透明だとクリックが後ろへ抜けるので、目に見えない濃さで塗る
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        glow.cornerRadius = 12
        glow.opacity = 0
        layer?.addSublayer(glow)
        frost.material = .hudWindow   // メニューバーの地と、ほとんど同じ色になる
        frost.state = .active
        frost.alphaValue = 0
        frost.maskImage = NSImage(size: CGSize(width: 32, height: 24), flipped: false) { NSBezierPath(roundedRect: $0, xRadius: 12, yRadius: 12).fill(); return true }
        frost.wantsLayer = true
        light.cornerRadius = 12
        light.opacity = Self.lit
        frost.layer?.addSublayer(light)
        frost.layer?.addSublayer(arrow)
        addSubview(frost)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("しまったアイコンを表示")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = CGRect(x: bounds.midX - 16, y: bounds.midY - 12, width: 32, height: 24)
        let tint = NSColor(white: effectiveAppearance.isDark ? 1 : 0, alpha: 1)
        glow.backgroundColor = tint.cgColor
        frost.frame = glow.frame
        light.frame = frost.bounds
        light.backgroundColor = tint.cgColor
        if let image = NSImage(systemSymbolName: "chevron.backward.2", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium).applying(.init(paletteColors: [tint.withAlphaComponent(0.85)]))) {
            arrow.contentsScale = window?.backingScaleFactor ?? 2
            arrow.contents = image.layerContents(forContentsScale: arrow.contentsScale)
            arrow.bounds.size = image.size
            arrow.position = CGPoint(x: frost.bounds.midX, y: frost.bounds.midY)
        }
        CATransaction.commit()
    }
    private func refresh() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        glow.opacity = targeted ? 0.3 : open ? Self.lit : 0
        CATransaction.commit()
    }

    /// 矢印を、箱のある下へ向ける。閉じるときは「«」と重なる向きまで戻してから消す。
    private func turn() {
        if open { fade(to: 1) }
        CATransaction.begin()
        CATransaction.setAnimationDuration(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : open ? 0.2 : 0.13)
        CATransaction.setCompletionBlock { [weak self] in if self?.open == false { self?.fade(to: 0) } }
        arrow.setAffineTransform(open ? CGAffineTransform(rotationAngle: .pi / 2) : .identity)
        CATransaction.commit()
    }
    private func fade(to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { $0.duration = 0.04; frost.animator().alphaValue = alpha }
    }
    /// 「«」が横へ動く前に、すぐ消す。
    func vanish() {
        open = false
        NSAnimationContext.runAnimationGroup { $0.duration = 0; frost.animator().alphaValue = 0 }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func viewDidChangeEffectiveAppearance() { needsLayout = true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked(event.modifierFlags.contains(.control)) }
    override func rightMouseDown(with event: NSEvent) { clicked(true) }
    override func accessibilityPerformPress() -> Bool { clicked(false); return true }
    override func accessibilityPerformShowMenu() -> Bool { clicked(true); return true }
}

extension NSAppearance { var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua } }
