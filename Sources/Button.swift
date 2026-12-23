import AppKit

/// 標準の「«」の上に重ねる、目に見えないボタン。macOS が横に広げる代わりに、箱を出す。
/// 「«」には何も描き足さない。押したときと、アイコンを持ってきたときだけ、後ろを薄く光らせる。
final class ButtonView: NSView {
    static let margin: CGFloat = 9   // 「«」より、左右にこれだけ広い

    let clicked: (Bool) -> Void
    var open = false { didSet { if open != oldValue { refresh() } } }
    /// アイコンを上に持ってきている間
    var targeted = false { didSet { if targeted != oldValue { refresh() } } }

    private let glow = CALayer()

    init(clicked: @escaping (Bool) -> Void) {
        self.clicked = clicked
        super.init(frame: .zero)
        wantsLayer = true
        // 完全に透明だとクリックが後ろへ抜けるので、目に見えない濃さで塗る
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        glow.cornerRadius = 12
        glow.opacity = 0
        layer?.addSublayer(glow)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("しまったアイコンを表示")
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = CGRect(x: bounds.midX - 16, y: bounds.midY - 12, width: 32, height: 24)
        glow.backgroundColor = NSColor(white: effectiveAppearance.isDark ? 1 : 0, alpha: 1).cgColor
        CATransaction.commit()
    }
    private func refresh() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        glow.opacity = targeted ? 0.3 : open ? 0.17 : 0
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() { needsLayout = true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked(event.modifierFlags.contains(.control)) }
    override func rightMouseDown(with event: NSEvent) { clicked(true) }
    override func accessibilityPerformPress() -> Bool { clicked(false); return true }
    override func accessibilityPerformShowMenu() -> Bool { clicked(true); return true }
}

extension NSAppearance { var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua } }
