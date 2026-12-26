import AppKit

/// ⌘を押している間だけ、メニューバーのほかのアプリのアイコンに重ねる、透明な窓。
/// しまったアイコンがある間は、macOS が⌘ドラッグを受け付けず、つかんだアイコンを薄くしてから元の場所へ戻す。
/// 押したことをこちらで受け取って、macOS には渡さない。本物は動かず、ポインタに付く絵だけが動く。
/// 重ねそこねたときは、macOS にも伝わるだけで、しまうことはできる。
@MainActor
final class Shield {
    private let active: () -> Bool              // 今、重ねてよいか。すぐ答えられること
    private let frames: () async -> [CGRect]    // 重ねる場所。左下が原点の画面座標。読むのに 0.1 秒ほどかかる
    private let grab: (NSPoint) -> Void
    private var panels: [NSPanel] = []
    private var timer: Timer?
    private var last: [CGRect] = []   // 前に読んだ場所。読み直すまでの間に合わせに使う
    private var read = Date.distantPast
    private var reading = false
    private var epoch = 0   // 並びが変わった回数。読んでいる途中で変わったら、その結果は使わない

    init(active: @escaping () -> Bool, frames: @escaping () async -> [CGRect], grab: @escaping (NSPoint) -> Void) {
        (self.active, self.frames, self.grab) = (active, frames, grab)
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] _ in MainActor.assumeIsolated { self?.changed() } }
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.changed() }
            return event
        }
    }

    /// ポインタがメニューバーにある間は、⌘を押す前から場所を読んでおく。ときどき呼ぶこと。
    func warm() { if timer == nil, active() { refresh(every: 2) } }
    /// 並びが変わったら、前に読んだ場所を捨てる。
    func forget() { (last, read, epoch) = ([], .distantPast, epoch + 1) }

    private func changed() {
        guard NSEvent.modifierFlags.contains(.command) else { return stop() }
        guard timer == nil else { return }
        // ⌘を離したことは、知らせが届かなくても気づけるように、自分でも見る。重ねたままだと、アイコンを押せなくなる
        timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer!, forMode: .common)
        tick()
    }
    private func tick() {
        guard NSEvent.modifierFlags.contains(.command) else { return stop() }
        guard active() else { return place([]) }
        if !panels.contains(where: \.isVisible) { place(last) }   // すぐ押されても受け取れるように、まず前に読んだ場所に重ねる
        refresh(every: 0.4)
    }
    private func refresh(every gap: TimeInterval) {
        guard !reading, Date().timeIntervalSince(read) > gap else { return }
        reading = true
        Task {
            let now = epoch, found = await frames()
            reading = false
            guard now == epoch else { return }
            (last, read) = (found, Date())
            if timer != nil, NSEvent.modifierFlags.contains(.command), active() { place(last) }
        }
    }
    private func stop() {
        timer?.invalidate()
        timer = nil
        place([])
    }
    private func place(_ frames: [CGRect]) {
        while panels.count < frames.count { panels.append(panel()) }
        for (index, panel) in panels.enumerated() {
            guard index < frames.count else { panel.orderOut(nil); continue }
            if panel.frame != frames[index] { panel.setFrame(frames[index], display: false) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }
    private func panel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.ignoresMouseEvents = false   // 透明なままで、押したことを受け取る
        panel.level = NSWindow.Level(NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
        panel.contentView = Catch { [weak self] in if NSEvent.modifierFlags.contains(.command) { self?.grab(NSEvent.mouseLocation) } }
        return panel
    }

    private final class Catch: NSView {
        private let down: () -> Void
        init(_ down: @escaping () -> Void) { self.down = down; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { down() }
    }
}
