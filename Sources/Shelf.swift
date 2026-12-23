import AppKit
import Observation

/// 区切りを持ち、しまう・出す・押すを受け持つ。
/// ボタンは1つだけ: ふだんは macOS の「«」を使い、「«」が出ていないときだけ自分の矢印を出す。
@MainActor @Observable
final class Shelf {
    struct Entry: Identifiable { let id: String; let pid: pid_t; let name: String; var glyph: NSImage? }

    private(set) var entries: [Entry] = []
    private(set) var trusted = AXIsProcessTrusted()
    private(set) var canSeeIcons = CGPreflightScreenCaptureAccess()

    @ObservationIgnored let chevron: NSStatusItem
    @ObservationIgnored private let separator: NSStatusItem
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var glyphs: [String: NSImage] = [:]

    init() {
        // 初めてのときだけ場所を決める。あとは⌘ドラッグで動かした場所を macOS が覚える
        let d = UserDefaults.standard
        if d.object(forKey: "NSStatusItem Preferred Position chevron") == nil {
            let key = "NSStatusItem Preferred Position divider"
            if d.object(forKey: key) == nil { d.set(378.0, forKey: key) }
            d.set(d.double(forKey: key) - 1, forKey: "NSStatusItem Preferred Position chevron")
        }
        chevron = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        chevron.autosaveName = "chevron"
        separator = NSStatusBar.system.statusItem(withLength: 8)
        separator.autosaveName = "divider"
        chevron.isVisible = true
        setOpen(false)
        chevron.button?.setAccessibilityLabel("しまったアイコンを表示")
    }

    func setOpen(_ open: Bool) {
        isOpen = open
        chevron.button?.image = Mark.image(open: open, dark: barAppearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        onOpenChanged?(open)
    }
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored var onOpenChanged: ((Bool) -> Void)?
    var barAppearance: NSAppearance? { separator.button?.effectiveAppearance }

    private(set) var overflow: CGRect?
    /// 「«」の場所が変わったとき（nil は、出ていない・操作中）
    @ObservationIgnored var onButtonMoved: ((CGRect?) -> Void)?

    /// 区切りの右端。これより左が「しまう」側。
    private var edge: CGFloat { separator.button?.window?.frame.maxX ?? 0 }

    func track() {
        guard !busy else { return }
        overflow = trusted ? MenuBar.overflowFrame() : nil
        let needsOwn = overflow == nil
        if chevron.isVisible != needsOwn { chevron.isVisible = needsOwn; setOpen(isOpen) }
        onButtonMoved?(overflow)
        // 何かの拍子にしまえていなければ、やり直す
        if trusted, !entries.isEmpty, separator.length <= 8, Date().timeIntervalSince(lastFix) > 5 {
            lastFix = Date()
            busy = true
            Task { await finish() }
        }
    }
    @ObservationIgnored private var lastFix = Date.distantPast

    private var leftLimit: CGFloat {
        guard let screen = separator.button?.window?.screen ?? NSScreen.main else { return 0 }
        return screen.auxiliaryTopRightArea?.minX ?? screen.frame.midX
    }

    // MARK: しまう・戻す

    func refreshPermissions() { trusted = AXIsProcessTrusted(); canSeeIcons = CGPreflightScreenCaptureAccess() }

    /// いったん全部出して、並びと絵を読み直し、またしまう。
    func rescan() async {
        refreshPermissions()
        guard trusted, !busy else { return }
        busy = true
        reveal()
        try? await Task.sleep(for: .milliseconds(450))
        await expand()
        let hidden = MenuBar.items().filter { Layout.isHidden(itemMidX: $0.frame.midX, edge: edge) }
        var found: [Entry] = []
        for item in hidden {
            if canSeeIcons, let g = await MenuBar.glyph(item) { glyphs[item.id] = g }
            found.append(entry(item))
        }
        // 数が多くて macOS に畳まれたままのものは、前に見つけたものを残す
        let kept = entries.filter { old in !found.contains { $0.id == old.id }
            && NSRunningApplication(processIdentifier: old.pid)?.isTerminated == false
            && MenuBar.item(id: old.id, pid: old.pid) == nil }
        // 箱の中の順番は覚えておき、読み直しても変わらないようにする
        let ids = Layout.ordered((kept + found).map(\.id), like: UserDefaults.standard.stringArray(forKey: "order") ?? [])
        entries = ids.compactMap { id in (kept + found).first { $0.id == id } }
        if !entries.isEmpty { UserDefaults.standard.set(ids, forKey: "order") }
        await finish()
        // 起動した直後などは、読み取りが空になることがある
        if entries.isEmpty, retries < 3 {
            retries += 1
            try? await Task.sleep(for: .seconds(3))
            await rescan()
        } else { retries = 0 }
    }

    private func entry(_ item: BarItem) -> Entry {
        let icon = NSRunningApplication(processIdentifier: item.pid)?.icon
        return Entry(id: item.id, pid: item.pid, name: item.name, glyph: glyphs[item.id] ?? icon)
    }

    /// 区切りを広げてしまう。幅がわずかに合わないと無視されるので、「«」が出るまで少しずつ狭める。
    private func hide() async {
        // 左に広がったものを畳んだ直後は、区切りがまだノッチの左にある。右に戻ってから幅を決める
        for _ in 0..<15 where edge <= leftLimit { try? await Task.sleep(for: .milliseconds(40)) }
        if edge <= leftLimit { reveal(); try? await Task.sleep(for: .milliseconds(350)) }
        let full = Layout.hidingLength(edge: edge, leftLimit: leftLimit)
        for trim in stride(from: CGFloat(0), through: 60, by: 12) {
            separator.length = max(8, full - trim)
            try? await Task.sleep(for: .milliseconds(180))
            if MenuBar.overflowFrame() != nil,
               !MenuBar.items().contains(where: { Layout.isHidden(itemMidX: $0.frame.midX, edge: edge) }) { return }
        }
    }
    private func reveal() { onButtonMoved?(nil); separator.length = 8 }
    private func finish() async { await collapse(); if !entries.isEmpty { await hide() }; busy = false; track() }

    /// 区切りを縮めてもノッチの右に入りきらないものは、macOS が「«」に畳んだままで、場所も調べられない。
    /// そのときだけ、本物の「«」を押して広げる。
    private func expand() async {
        onButtonMoved?(nil)
        for _ in 0..<3 {
            try? await Task.sleep(for: .milliseconds(80))   // 重ねた「⌄」が消えるのを待たないと、クリックが届かない
            guard let mark = MenuBar.overflowFrame() else { return }
            MenuBar.click(CGPoint(x: mark.midX, y: mark.midY))
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(40))
                if MenuBar.overflowFrame(expanded: true) != nil {
                    try? await Task.sleep(for: .milliseconds(200))
                    return
                }
            }
        }
    }
    /// 広がったままだと、区切りを広げても畳まれない。
    private func collapse() async {
        guard let mark = MenuBar.overflowFrame(expanded: true) else { return }
        MenuBar.click(CGPoint(x: mark.midX, y: mark.midY))
        for _ in 0..<20 where MenuBar.overflowFrame(expanded: true) != nil { try? await Task.sleep(for: .milliseconds(40)) }
    }

    /// 終わったアプリを箱から消す。
    func prune() { entries.removeAll { NSRunningApplication(processIdentifier: $0.pid)?.isTerminated != false } }

    private func waitFor(_ entry: Entry) async -> BarItem? {
        reveal()
        var last: CGRect?
        for turn in 0..<60 {
            if turn == 10, last == nil { await expand() }
            if let item = MenuBar.item(id: entry.id, pid: entry.pid) {
                if item.frame == last { return item }   // 動き終わるのを待つ
                last = item.frame
            }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return nil
    }

    // MARK: 操作

    /// 一瞬戻して本物のアイコンを押し、メニューが閉じたらまたしまう。
    @discardableResult
    func press(_ entry: Entry) async -> Bool {
        guard !busy else { return false }
        busy = true
        reveal()
        try? await Task.sleep(for: .milliseconds(350))
        // ノッチの右に出てこないものは、メニューがノッチの左に開いてしまうので、写しを出す
        if MenuBar.item(id: entry.id, pid: entry.pid) == nil, let rows = await readMenu(entry) {
            await finish()
            guard let row = MenuMirror.choose(rows, at: menuPoint()) else { return true }
            busy = true
            await expand()
            var done = false
            if let icon = MenuBar.element(id: entry.id, pid: entry.pid) { done = await MenuMirror.press(row, in: icon) }
            try? await Task.sleep(for: .milliseconds(200))
            await finish()
            return done
        }
        let done = await pressNow(entry)
        await finish()
        return done
    }

    /// 写しのメニューを出す場所（「⌄」の左下）
    @ObservationIgnored var menuPoint: () -> NSPoint = { NSEvent.mouseLocation }

    private func readMenu(_ entry: Entry) async -> [MenuRow]? {
        await expand()
        guard let icon = MenuBar.element(id: entry.id, pid: entry.pid) else { return nil }
        return await MenuMirror.read(icon)
    }

    private func pressNow(_ entry: Entry) async -> Bool {
        guard let item = await waitFor(entry) else { return false }
        let before = MenuBar.popups(of: item.pid)
        MenuBar.click(CGPoint(x: item.frame.midX, y: item.frame.midY))
        var opened: Set<Int> = []
        for _ in 0..<30 where opened.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
            opened = MenuBar.popups(of: item.pid).subtracting(before)
        }
        guard !opened.isEmpty else { return false }
        while !MenuBar.popups(of: item.pid).isDisjoint(with: opened) { try? await Task.sleep(for: .milliseconds(150)) }
        return true
    }

    /// 箱から出して、区切りのすぐ右に置く。
    @discardableResult
    func takeOut(_ entry: Entry) async -> Bool {
        guard !busy else { return false }
        busy = true
        let done = await takeOutNow(entry)
        await finish()
        return done
    }

    private func takeOutNow(_ entry: Entry) async -> Bool {
        guard let item = await waitFor(entry) else { return false }
        MenuBar.commandDrag(from: CGPoint(x: item.frame.midX, y: item.frame.midY),
                            to: CGPoint(x: edge + 6, y: item.frame.midY))
        try? await Task.sleep(for: .milliseconds(400))
        guard let now = MenuBar.item(id: entry.id, pid: entry.pid), now.frame.midX > edge else { return false }
        entries.removeAll { $0.id == entry.id }
        return true
    }

    /// 区切りの左へ戻してしまう。
    @discardableResult
    func putAway(_ item: BarItem) async -> Bool {
        guard !busy else { return false }
        busy = true
        let done = await putAwayNow(item)
        await finish()
        return done
    }

    private func putAwayNow(_ item: BarItem) async -> Bool {
        reveal()
        try? await Task.sleep(for: .milliseconds(400))
        guard let now = MenuBar.item(id: item.id, pid: item.pid), let sep = separator.button?.window?.frame else { return false }
        MenuBar.commandDrag(from: CGPoint(x: now.frame.midX, y: now.frame.midY), to: CGPoint(x: sep.minX - 6, y: now.frame.midY))
        try? await Task.sleep(for: .milliseconds(400))
        guard let moved = MenuBar.item(id: item.id, pid: item.pid),
              Layout.isHidden(itemMidX: moved.frame.midX, edge: edge) else { return false }
        if let g = await MenuBar.glyph(moved) { glyphs[item.id] = g }
        entries.removeAll { $0.id == item.id }
        entries.append(entry(moved))
        return true
    }
}
