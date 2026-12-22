import AppKit

/// メニューバーに置く区切り。これより左のアイコンが、標準の「«」にしまわれる。
/// しまっている間は見えない幅広の区切り、広げている間は「»」のボタンになる。
@MainActor
final class Fold: NSObject {
    private enum State { case open, closing, closed }

    private let item: NSStatusItem
    private var state = State.open
    private var edge: CGFloat = 0            // しまい終えたときの、区切りの右端
    private var popupsAtOpen: Set<Int> = []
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
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }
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
        popupsAtOpen = popups()
        item.length = Layout.markLength
        showMark()
    }

    private func showMark() {
        item.button?.image = NSImage(systemSymbolName: "chevron.right.2", accessibilityDescription: "メニューバー項目をしまう")?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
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

    @objc private func clicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true else { return close() }
        item.menu = menu()
        item.button?.performClick(nil)
        item.menu = nil
    }

    /// 広げたあと、メニューバーの外を押したらしまう。開いたメニューを使っている間は待つ。
    private func clickedElsewhere() {
        guard state == .open, let screen, NSEvent.mouseLocation.y < screen.frame.maxY - 40 else { return }
        after(0.4) { self.closeWhenFree() }
    }

    private func closeWhenFree() {
        guard state == .open else { return }
        if popups().subtracting(popupsAtOpen).isEmpty { close() } else { after(0.5) { self.closeWhenFree() } }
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
