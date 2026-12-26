import AppKit

/// アイコンを動かしている間の見た目と、行き先の判定。
/// 箱から出すときは、ポインタについてくる絵と、入る場所の線を出す。
/// メニューバーの⌘ドラッグも、しまったアイコンがある間は同じにする（macOS が並べ替えを受け付けず、本物は動かないため）。
/// 「«」がなくて macOS が本物を動かすときは、絵を出さずに行き先だけを見る。
/// ほかのアプリのアイコンの上ではマウスの知らせが届かないので、ボタンが離れるまで自分で見る。
@MainActor
final class DragLoop {
    /// line は、線を出す横の位置。sink は、離したときに絵が吸い込まれる場所（「«」の中央）。
    struct Target { let spot: Shelf.Spot; var line: CGFloat?; var sink: NSPoint? }

    private(set) var running = false
    private let picture = NSImageView()
    private let ghost = DragLoop.panel(), line = DragLoop.panel()
    private var timer: Timer?
    private var grip = CGSize.zero   // ポインタから、絵の中心までのずれ

    init() {
        ghost.contentView = picture
        let bar = NSView()
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 1.25
        line.contentView = bar
    }

    /// find は、その場所で離したらどこに入るか。over は、行き先が変わるたびに呼ぶ。tap は、動かさないまま離したとき。
    /// grip は、つかんだ場所から絵の中心までのずれ（つかんだアイコンが、その場から持ち上がって見えるように）。
    func start(from: NSPoint, image: NSImage?, tint: NSColor, grip: CGSize = .zero, find: @escaping (NSPoint) -> Target?, over: @escaping (Shelf.Spot?) -> Void,
               tap: @escaping () -> Void = {}, drop: @escaping (Shelf.Spot) -> Void) {
        guard !running else { return }
        running = true
        self.grip = grip
        picture.image = nil
        if let image { show(image) }
        line.contentView?.layer?.backgroundColor = tint.cgColor
        let bar = (NSScreen.screens.first?.frame.maxY ?? 0) - 19
        var moved = false
        timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let p = NSEvent.mouseLocation
                moved = moved || hypot(p.x - from.x, p.y - from.y) > 4
                let target = moved ? find(p) : nil
                guard NSEvent.pressedMouseButtons & 1 == 1 else {
                    let home = NSPoint(x: from.x + grip.width, y: from.y + grip.height)
                    self.stop(flyingTo: target?.sink ?? target?.line.map { NSPoint(x: $0, y: bar) } ?? home, shrinking: target?.sink != nil)
                    over(nil)
                    if let target { drop(target.spot) } else if !moved { tap() }
                    return
                }
                guard moved else { return }
                over(target?.spot)
                if self.picture.image != nil {
                    self.ghost.setFrameOrigin(self.origin(at: p))
                    if !self.ghost.isVisible { self.ghost.alphaValue = 1; self.ghost.orderFrontRegardless() }
                }
                if let x = target?.line {
                    self.line.setFrame(CGRect(x: x - 1.25, y: bar - 11, width: 2.5, height: 22), display: true)
                    self.line.orderFrontRegardless()
                } else { self.line.orderOut(nil) }
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }
    private func origin(at p: NSPoint) -> NSPoint { NSPoint(x: p.x + grip.width - ghost.frame.width / 2, y: p.y + grip.height - ghost.frame.height / 2) }

    /// ポインタに付ける絵。つかんだあとで撮れたときは、動かしている途中で渡す。
    func show(_ image: NSImage) {
        guard running else { return }
        picture.image = image
        ghost.setContentSize(image.size)
    }

    /// 絵は、入る場所へ（行き先がなければ、元の場所へ）吸い込まれるように消える。p は、絵の中心の行き先。shrinking は、小さくなりながら入るとき。
    private func stop(flyingTo p: NSPoint, shrinking: Bool) {
        timer?.invalidate()
        timer = nil
        running = false
        line.orderOut(nil)
        guard ghost.isVisible else { return }
        NSAnimationContext.runAnimationGroup({
            $0.duration = 0.2
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let scale: CGFloat = shrinking ? 0.5 : 1, size = CGSize(width: ghost.frame.width * scale, height: ghost.frame.height * scale)
            ghost.animator().setFrame(CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), display: true)
            ghost.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated { if self?.running == false { self?.ghost.orderOut(nil) } }
        })
    }

    private static func panel() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 22, height: 22), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false; panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
        return panel
    }
}
