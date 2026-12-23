import AppKit

/// メニューバーに置く区切り。これより左のアイコンが、標準の「«」にしまわれる。
/// しまっている間は見えない幅広の区切り、広げている間は境目を示す細い線になる。
/// 開け閉めのボタンは標準の「«」「»」だけにする（自分の「»」を出すと2つ並ぶ）。
@MainActor
final class Fold: NSObject {
    private enum State { case open, closing, closed }

    private let item: NSStatusItem
    private var state = State.open
    private var edge: CGFloat = 0            // しまい終えたときの、区切りの右端
    private var openedAt = Date.distantPast
    private var monitor: Any?
    private var timer: Timer?
    var menu: () -> NSMenu = { NSMenu() }

    override init() {
        // 初めてのときだけ場所を決める。あとは⌘ドラッグで動かした場所を macOS が覚える
        let key = "NSStatusItem Preferred Position separator"
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(378.0, forKey: key) }
        item = NSStatusBar.system.statusItem(withLength: Layout.markLength)
        item.autosaveName = "separator"
        super.init()
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        showMark()
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: item.button?.window)
        NotificationCenter.default.addObserver(self, selector: #selector(refit), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let dragging = event.modifierFlags.contains(.command)   // ⌘ドラッグで並べ替えている
            MainActor.assumeIsolated { if !dragging { self?.clickedElsewhere() } }
        }
        // 前面のアプリが変わると、macOS は自分で畳む。それに合わせてしまう
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
    }

    private var frame: CGRect { item.button?.window?.frame ?? .zero }
    private var screen: NSScreen? { item.button?.window?.screen ?? NSScreen.main }
    private var leftLimit: CGFloat { screen.map { $0.auxiliaryTopRightArea?.minX ?? $0.frame.midX } ?? 0 }

    // MARK: しまう・広げる

    func close() {
        guard state == .open else { return }
        state = .closing
        let openEdge = frame.maxX
        item.button?.image = nil
        item.length = Layout.hidingLength(edge: openEdge, leftLimit: leftLimit)
        after(0.4) {
            guard self.state == .closing else { return }
            self.state = .closed
            // しまうと右端も少しずれる。幅は計算し直さず、ここからの変化だけを見る
            self.edge = min(self.frame.maxX, openEdge)
            self.check()
        }
    }

    func open() {
        guard state != .open else { return }
        state = .open
        openedAt = Date()
        item.length = Layout.markLength
        showMark()
    }

    /// 境目の細い線。
    private func showMark() {
        let line = NSImage(size: NSSize(width: 1, height: 14), flipped: false) { rect in
            NSColor.black.withAlphaComponent(0.4).setFill()
            rect.fill()
            return true
        }
        line.isTemplate = true
        line.accessibilityDescription = "しまうアイコンの境目"
        item.button?.image = line
    }

    /// 標準の「«」が押されると、macOS が区切りごと左へ動かす。それを見て、すぐ隣に並ぶ形へ直す。
    @objc private func moved() { if state == .closed, Layout.isExpanded(maxX: frame.maxX, leftLimit: leftLimit) { open() } }

    /// 右側のアイコンの幅が変わると、ちょうどの幅も変わる。
    private func check() {
        guard state == .closed else { return }
        moved()
        guard state == .closed else { return }
        if Layout.isIgnored(maxX: frame.maxX, edge: edge, length: item.length) { return refit() }
        let change = frame.maxX - edge
        if abs(change) > 1 {
            edge = frame.maxX
            item.length = max(Layout.markLength, item.length + change)
        }
    }

    @objc private func refit() {
        guard state == .closed else { return }
        open()
        after(0.4) { self.close() }
    }

    // MARK: 操作

    /// 境目の線を押したら設定を出す。
    @objc private func clicked() {
        item.menu = menu()
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func appChanged() { after(0.4) { self.close() } }

    /// 標準の「»」が押されたらしまう。「»」の位置は許可なしには分からないので、線より左のクリックを見る。
    /// 「»」以外を押したときは macOS が広げたままなので、しまえない（メニューが開いたら、しまったアイコンのほう）。
    private func clickedElsewhere() {
        let mouse = NSEvent.mouseLocation
        // 広げるために「«」を押したクリックは数えない
        guard state == .open, Date().timeIntervalSince(openedAt) > 0.3, let screen,
              mouse.y > screen.frame.maxY - 40, mouse.x > leftLimit, mouse.x < frame.minX else { return }
        let before = popups()
        after(0.3) { if self.popups().subtracting(before).isEmpty { self.close() } }
    }

    /// メニューなど、手前に出ている窓の番号（中身は読まない）。
    private func popups() -> Set<Int> {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(list.filter { (20...101).contains($0[kCGWindowLayer as String] as? Int ?? 0) }.compactMap { $0[kCGWindowNumber as String] as? Int })
    }

    private func after(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { MainActor.assumeIsolated { work() } }
    }
}
