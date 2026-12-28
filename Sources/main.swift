import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: Shelf!
    private var box: BoxPanel!
    private var button: NSPanel!     // 「«」の上に重ねる、目に見えないボタン
    private let selection = Selection()
    private var outside: Any?
    private var isOpen = false
    private var guide: GuideWindow?
    private var timer: Timer?, apps: NSKeyValueObservation?
    private let drag = DragLoop()
    private let updater = Updater()
    private var shield: Shield?
    private var grabbable: [BarItem] = []   // 透明な窓を重ねたアイコン。つかんだときに、読み直さずに使う
    private var listed: [Shelf.Entry] = []   // 「しまうアイコン」に並べたもの（左から）
    private var placed = CGRect.zero, reading = false, movedAgain = false, pressing = false
    private var unread = false   // 新しく開いたアプリがあるのに、読めていない
    private var looking = false  // 開いたアプリのアイコンを探している
    private var screens = AppDelegate.screenLayout()
    private var buttonView: ButtonView? { button.contentView as? ButtonView }

    func applicationDidFinishLaunching(_ note: Notification) {
        replaceOthers()
        shelf = Shelf()
        box = BoxPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        dress(box, level: .popUpMenu)
        box.contentView = NSHostingView(rootView: BoxView(shelf: shelf, selection: selection,
            press: { [weak self] in self?.press($0, right: $1) },
            drag: { [weak self] in self?.dragOut($0) },
            spread: { [weak self] in self?.spreadAll() },
            update: { [weak self] in self?.checkUpdate() }))
        box.allowsToolTipsWhenApplicationIsInactive = true   // 前面に出ないアプリなので、これがないと名前の吹き出しが出ない
        box.onKey = { [weak self] in self?.key($0) ?? false }
        box.onRight = { [weak self] in self?.pressSelected(right: true) }
        button = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        dress(button, level: .statusBar)
        button.contentView = ButtonView { [weak self] in self?.clicked(right: $0) }

        // 見つけたアップデートは、箱の下の1行で知らせる
        updater.onChange = { [weak self] in self?.selection.update = self?.updater.waiting == true }
        updater.onClose = { [weak self] in self?.later(0.5) { self?.goBack() } }   // 窓が閉じきってから、前面を元のアプリへ返す

        shelf.onClick = { [weak self] in self?.clicked(right: $0) }
        shelf.onButtonMoved = { [weak self] in self?.placeButton($0) }
        shelf.onBarHidden = { [weak self] in self?.close(); self?.placeButton(nil) }   // 全画面の動画などでメニューバーが隠れたら、一緒に隠れる
        shelf.menuPoint = { [weak self] in
            let button = self?.buttonFrame ?? .zero
            return NSPoint(x: button.minX + 5, y: button.minY - 4)
        }

        let workspace = NSWorkspace.shared.notificationCenter
        // 起動と終了の知らせ（didLaunch / didTerminate）は、Dock に出ない常駐アプリでは届かない。メニューバーのアプリはほとんどがそれなので、一覧を見張る
        apps = NSWorkspace.shared.observe(\.runningApplications, options: [.new, .old]) { [weak self] _, change in
            let launched = change.kind == .insertion ? change.newValue ?? [] : [], quit = change.kind == .removal
            DispatchQueue.main.async { MainActor.assumeIsolated { quit ? self?.shelf.prune() : self?.appsLaunched(launched) } }
        }
        workspace.addObserver(self, selector: #selector(close), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(close), name: NSWindow.didResignKeyNotification, object: box)
        NotificationCenter.default.addObserver(self, selector: #selector(boxResized), name: NSWindow.didResizeNotification, object: box)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // しまったアイコンがある間の⌘ドラッグは、こちらで受け取る（macOS に渡すと、つかんだアイコンが薄くなって元の場所へ戻る）
        shield = Shield(active: { [weak self] in
            guard let self else { return false }
            return !self.drag.running && !self.isOpen && !self.shelf.busy && self.shelf.barShown && self.inBar(NSEvent.mouseLocation)
        }, frames: { [weak self] in await self?.shieldFrames() ?? [] }, grab: { [weak self] in self?.dragFromBar(at: $0, among: self?.grabbable) })
        // メニューバーのアイコンを⌘ドラッグし始めたら、「«」にしまえるようにする
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard event.modifierFlags.contains(.command) else { return }
            let p = event.locationInWindow   // 窓のない知らせなので、画面の座標
            MainActor.assumeIsolated { self?.dragFromBar(at: p) }
        }
        timer = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.shelf.track()
                self?.shield?.warm()
                MenuBar.watch { self?.barMoved() }
            }
        }
        timer?.tolerance = 0.1
        RunLoop.main.add(timer!, forMode: .modalPanel)

        // 初めて開いたときと、許可がないときは、案内から始める
        guard shelf.trusted, UserDefaults.standard.bool(forKey: "started") else { return showGuide() }
        Task {
            try? await Task.sleep(for: .seconds(1))
            await shelf.ready()
        }
    }

    /// 別の場所に置いた写し（ダウンロードした新しい版など）が動いていたら、あとから開いたこちらに替わる。2つ動くと、並びを取り合う。
    private func replaceOthers() {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").filter { $0 != .current }
        others.forEach { $0.terminate() }
        for _ in 0..<40 where others.contains(where: { !$0.isTerminated }) { RunLoop.current.run(until: Date() + 0.05) }
        others.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }   // 確認の窓を出したままだと、終わってくれない
    }

    /// もう一度開いたら、箱を出す。案内の途中なら、案内を前に出す。
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { guide == nil ? open() : showGuide(); return false }

    private func dress(_ panel: NSPanel, level: NSWindow.Level) {
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]   // Mission Control では、メニューバーと一緒に隠れる
    }

    // MARK: 読み直すきっかけ

    /// 開いたアプリがアイコンを出したら、箱に入れる。アイコンは、起動してしばらくたってから出るアプリもあるので、3回見る。
    private func appsLaunched(_ apps: [NSRunningApplication]) {
        // 起動した瞬間は、まだ名前が分からないことがある
        for app in apps where app.bundleIdentifier?.hasPrefix("com.apple.") != true {
            for delay in [2.0, 10, 30] { later(delay) { self.look(app, last: delay == 30) } }
        }
    }
    private func look(_ app: NSRunningApplication, last: Bool, turn: Int = 0) {
        guard !app.isTerminated, shelf.isUnknown(app) else { return }
        // 箱やメニューを使っている間は、待つ。メニューバーが隠れている間（全画面の動画など）は、出てくるまで何度でも待つ
        let again = { if turn < 30 { self.later(2) { self.look(app, last: last, turn: self.shelf.barShown ? turn + 1 : turn) } } }
        if looking || isOpen || drag.running || pressing || shelf.busy || MenuBar.isBusy() { return again() }
        looking = true   // いくつも同時に開いたときは、1つずつ
        Task {
            defer { looking = false }
            switch await shelf.probe(app, last: last) {
            case .later: again()
            case .blind: unread = true   // 並び順を書き換えられないときは、広げて読むしかない。勝手には広げず、次に箱を開くときに読む
            case .found, .none: break
            }
        }
    }
    private func later(_ delay: Double, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated(work) }
    }

    /// 画面の構成が変わったら、読み直す。スリープからの復帰などでも届くので、並びが同じなら何もしない（読むにはアイコンの列を広げるので、目に付く）。
    @objc private func screenChanged() {
        let now = Self.screenLayout()
        guard now != screens else { return }
        screens = now
        rescanSoon()
    }
    private static func screenLayout() -> [String] { NSScreen.screens.map { "\($0.frame) \($0.auxiliaryTopRightArea ?? .zero)" } }
    private func rescanSoon(after delay: Double = 2) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rescanNow), object: nil)
        perform(#selector(rescanNow), with: nil, afterDelay: delay)
    }
    @objc private func rescanNow() {
        // 箱やメニューを使っている間は、待つ
        if isOpen || drag.running || shelf.busy || shelf.isSpread || !shelf.barShown || MenuBar.isBusy() { rescanSoon() } else { Task { await shelf.rescan() } }
    }

    // MARK: ボタン

    private func clicked(right: Bool) {
        if isOpen, !right { return close() }
        guard shelf.holding || shelf.isSpread && !right else { return right ? showMenu() : open() }
        Task {
            // 出したアイコンの窓が残っていたら、片づける。標準の「»」が開いていたら、閉じてから箱を出す
            if shelf.holding { await shelf.release() } else { await shelf.fold() }
            if right { showMenu() } else { open() }
        }
    }
    @objc private func spreadAll() { close(); Task { await shelf.spreadAll() } }

    /// 隣のアイコンが増えたり減ったりして「«」が動き始めたら、すぐに追いかける。
    private func barMoved() {
        guard !reading else { movedAgain = true; return }
        guard button.isVisible else { return }
        reading = true
        Task {
            if let mark = await MenuBar.findMark(), button.isVisible { placeButton(mark.frame) }
            try? await Task.sleep(for: .milliseconds(100))
            reading = false
            if movedAgain { movedAgain = false; barMoved() }
        }
    }

    private func placeButton(_ mark: CGRect?) {
        guard let mark, let top = NSScreen.screens.first?.frame.maxY else { placed = .zero; shield?.forget(); return button.orderOut(nil) }
        let frame = CGRect(x: mark.minX - ButtonView.margin, y: top - mark.maxY - 1, width: mark.width + ButtonView.margin * 2, height: mark.height + 2)
        button.appearance = shelf.barAppearance   // メニューバーの文字の色（壁紙で変わる）に合わせる
        if placed != frame {   // 窓の位置は端数が丸められるので、頼んだ位置どうしで比べる
            placed = frame
            button.setFrame(frame, display: true)
            shield?.forget()   // 並びが変わった。前に読んだアイコンの場所は、もう使えない
            if isOpen, shelf.pressing == nil { placeBox() }
        }
        if !button.isVisible { button.orderFrontRegardless() }
    }

    /// 今のボタンの場所（左下が原点）
    private var buttonFrame: CGRect { button.isVisible ? placed : shelf.ownButtonFrame }

    // MARK: 箱

    /// tip は、出し入れのしかたを箱の下に添えるか（案内から初めて開いたとき）。
    private func open(tip: Bool = false) {
        shelf.refreshPermissions()
        guard shelf.trusted else { return showGuide() }
        guard shelf.hasRead else { Task { await shelf.ready(); showBox(tip: tip) }; return }   // 読む前に押されたら、空の箱を見せずに待つ
        if unread, NSWorkspace.shared.runningApplications.contains(where: shelf.isUnknown) {   // 並び順を書き換えられないまま、新しいアプリが開いていた
            unread = false
            Task { await shelf.rescan(); showBox(tip: tip) }
            return
        }
        showBox(tip: tip)
    }
    private func showBox(tip: Bool = false) {
        guard !isOpen else { return }
        shelf.prune()
        selection.index = nil
        selection.squeezed = shelf.isSqueezed()
        selection.tip = tip
        selection.down = button.isVisible   // 標準の「«」に重ねているときだけ、矢印は下を向く
        guard placeBox() else { return }
        isOpen = true
        box.orderFrontRegardless()
        box.makeKey()
        buttonView?.open = true
        withAnimation(.spring(duration: 0.24, bounce: 0.18)) { selection.shown = true }
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
    }

    /// 「«」の真下に置く。
    @discardableResult
    private func placeBox() -> Bool {
        let c = buttonFrame
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(c) }), let view = box.contentView else { return false }
        let size = view.fittingSize, shadow = BoxView.shadow
        let x = Layout.panelX(buttonMidX: c.midX, width: size.width, screen: (screen.frame.minX - shadow + 8)...(screen.frame.maxX + shadow - 8))
        box.setFrame(CGRect(x: x, y: c.minY - size.height + shadow - 6, width: size.width, height: size.height), display: true)
        return true
    }

    /// 開いている間に中身が増えたり減ったりしたら、「«」の下にそろえ直す。
    @objc private func boxResized() { if isOpen, shelf.pressing == nil { placeBox() } }

    @objc private func close() {
        guard isOpen else { return }
        isOpen = false
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
        buttonView?.open = false
        withAnimation(.easeOut(duration: 0.13)) { selection.shown = false } completion: { [weak self] in
            if self?.isOpen == false { self?.box.orderOut(nil) }   // 閉じかけでまた開いたら、消さない
        }
    }

    private func press(_ entry: Shelf.Entry, right: Bool) {
        guard shelf.pressing == nil, !pressing else { return }
        pressing = true   // 1回のクリックが、2か所から届くことがある（dragOut の tap）
        let right = right || NSEvent.modifierFlags.contains(.control)
        buttonView?.vanish()   // 押したアイコンが出てくる間、「«」は横へ動く
        Task {
            await shelf.press(entry, right: right) { close() }
            pressing = false
            if isOpen { buttonView?.open = true; placeBox() }   // 押せずに終わったときは、箱が開いたまま残る
        }
    }
    private func pressSelected(right: Bool) {
        if let index = selection.index, shelf.entries.indices.contains(index) { press(shelf.entries[index], right: right) }
    }

    private func key(_ event: NSEvent) -> Bool {
        let move: Layout.Move
        switch event.keyCode {
        case 53: close(); return true
        case 36, 49, 76:
            pressSelected(right: false)
            return true
        case 123: move = .left
        case 124: move = .right
        case 125: move = .down
        case 126: move = .up
        default:
            // ほかのキーは、受け取って何もしない（そのまま流すと、押すたびに警告音が鳴る）。⌘との組み合わせは、箱を閉じる
            if event.modifierFlags.contains(.command) { close() }
            return true
        }
        selection.index = Layout.select(selection.index, move, count: shelf.entries.count)
        return true
    }

    // MARK: 右クリックのメニュー

    private func showMenu() {
        close()
        shelf.refreshPermissions()
        let menu = NSMenu()
        if shelf.trusted {
            menu.addItem(withTitle: "しまうアイコン", action: nil, keyEquivalent: "").submenu = iconMenu()
            if BarOrder.table() == nil {
                menu.addItem(withTitle: "アイコンの出し入れを許可…", action: #selector(allowMoving), keyEquivalent: "").target = self
            }
            if !shelf.canSeeIcons {   // 案内で画面収録を後回しにした人が、あとから許可できるように
                menu.addItem(withTitle: "メニューバーと同じ絵で並べる…", action: #selector(showGuide), keyEquivalent: "").target = self
            }
            menu.addItem(withTitle: "アイコンを読み直す", action: #selector(rescanFresh), keyEquivalent: "").target = self
            menu.addItem(withTitle: "macOS標準の表示で広げる", action: #selector(spreadAll), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "許可の画面を開く…", action: #selector(showGuide), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "ログイン時に開く", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = Guide.System.mac.opensAtLogin() ? .on : .off
        if updater.isOn {
            menu.addItem(withTitle: updater.waiting ? "アップデートがあります…" : "アップデートを確認…", action: #selector(checkUpdate), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "MenuBarTuckを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        Task { await MenuMirror.popUp(menu, at: NSPoint(x: buttonFrame.minX + 5, y: buttonFrame.minY - 4)) }
    }

    @objc private func allowMoving() { _ = askAccessNow("どのアイコンも出し入れするには、許可が必要です") }
    /// 確認の窓は、Task の中から直に出すと、閉じるまでほかの Task が止まり、ボタンも動かなくなる。
    private func askAccess(_ title: String, _ hint: String) async -> Bool {
        await withCheckedContinuation { done in
            RunLoop.main.perform { MainActor.assumeIsolated { done.resume(returning: self.askAccessNow(title, hint)) } }
        }
    }
    private func askAccessNow(_ title: String, _ hint: String = "") -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = hint + "macOS が並び順を入れているフォルダを使います。次の画面ではフォルダを選んであるので、右下の「許可」を押すだけです。最初の1回だけです。"
        alert.addButton(withTitle: "次へ")
        alert.addButton(withTitle: "やめる")
        NSApp.comeFront()
        defer { goBack() }
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        let allowed = BarOrder.askAccess()
        if allowed == false { tell("並び順を読めませんでした", "フォルダは許可されましたが、中の並び順を読めません。macOS の作りが変わった可能性があります。") }
        return allowed == true
    }
    @objc private func rescanFresh() { Task { await shelf.rescan(fresh: true) } }

    /// メニューバーの並びのまま、しまっているものに印をつけて見せる。選ぶと、しまう・出すが切り替わる。
    private func iconMenu() -> NSMenu {
        let menu = NSMenu()
        let shown = shelf.shown().map { Shelf.Entry(id: $0.id, pid: $0.pid, name: $0.name, width: $0.frame.width, glyph: nil) }
        listed = shelf.entries + shown
        for (index, entry) in listed.enumerated() {
            let item = menu.addItem(withTitle: entry.name, action: #selector(toggleIcon), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index < shelf.entries.count ? .on : .off
            let icon = NSRunningApplication(processIdentifier: entry.pid)?.icon?.copy() as? NSImage
            icon?.size = NSSize(width: 16, height: 16)
            item.image = icon
        }
        return menu
    }
    @objc private func toggleIcon(_ sender: NSMenuItem) {
        var entry = listed[sender.tag]
        let hide = sender.state == .off
        Task {
            if hide, let item = MenuBar.item(id: entry.id, pid: entry.pid) { entry.glyph = await MenuBar.glyph(of: item) }
            await move(entry, to: hide ? .box : .bar(after: nil))
        }
    }

    // MARK: ドラッグ

    private var tint: NSColor { shelf.barAppearance?.isDark ?? true ? .white : .black }

    /// メニューバーの⌘ドラッグ。「«」（とその左）で離すとしまい、ほかの場所では並べ替える。
    /// p は、つかんだところ。アイコンを調べている間にも、ポインタは先へ進む。known は、少し前に読んだ並び（今もそこにあれば、読み直さない）。
    private func dragFromBar(at p: NSPoint, among known: [BarItem]? = nil) {
        guard inBar(p), shelf.barShown else { return }
        func find(in bar: [BarItem]) -> Int? { bar.firstIndex { ($0.frame.minX...$0.frame.maxX).contains(p.x) } }
        var bar = known ?? []
        if find(in: bar).map({ MenuBar.item(id: bar[$0].id, pid: bar[$0].pid)?.frame != bar[$0].frame }) ?? true { bar = shelf.shown() }
        guard let index = find(in: bar) else { return }
        let item = bar[index], before = index > 0 ? bar[index - 1].id : nil
        let glyph = Task { await MenuBar.glyph(of: item) }   // 箱に並べる絵。動かし始めると、macOS が縮めたり薄くしたりすることがあるので、つかんだときに撮る
        let others = bar.filter { $0.id != item.id }
        // 「«」が出ている間は、macOS が⌘ドラッグの並べ替えを受け付けず、本物は元の場所から動かない。代わりに、絵をポインタに付けて、入る場所を見せる
        let carried = MenuBar.overflowFrame() != nil, tint = tint
        let grip = CGSize(width: item.frame.midX - p.x, height: (NSScreen.screens.first?.frame.maxY ?? 0) - item.frame.midY - p.y)
        drag.start(from: p, image: carried ? shelf.glyph(of: item.id)?.image(tint: tint) : nil, tint: tint, grip: carried ? grip : .zero, find: { [weak self] p in
            guard let self, self.inBar(p) else { return nil }
            if p.x < self.buttonFrame.maxX { return .init(spot: .box, sink: carried ? NSPoint(x: self.buttonFrame.midX, y: self.buttonFrame.midY) : nil) }
            let target = self.slot(p.x, in: others)
            if target.spot == .bar(after: before) { return nil }   // 元の場所なら、何もしない
            return carried ? target : .init(spot: target.spot)
        }, over: { [weak self] in
            self?.buttonView?.targeted = $0 == .box
            if self?.drag.running == false { Task { try? await Task.sleep(for: .seconds(1.5)); await self?.shelf.keepOrder() } }
        },
           drop: { [weak self] spot in Task { await self?.settle(item, at: spot, glyph: await glyph.value, native: !carried) } })
        if carried { Task { if let picture = await glyph.value?.image(tint: tint) { drag.show(picture) } } }   // 今の見た目で撮れたら、差し替える
    }
    /// しまうときは、すぐ動かす。native は、macOS が本物を動かしているとき。並べ替えは、それが落ち着くのを待つ。
    private func settle(_ item: BarItem, at spot: Shelf.Spot, glyph: Glyph?, native: Bool) async {
        let entry = Shelf.Entry(id: item.id, pid: item.pid, name: item.name, width: item.frame.width, glyph: glyph)
        if spot != .box, native {
            try? await Task.sleep(for: .milliseconds(500))
            let bar = shelf.shown()
            if let now = bar.firstIndex(where: { $0.id == entry.id }), spot == .bar(after: now > 0 ? bar[now - 1].id : nil) { return }   // macOS が、もう並べ替えている
        }
        await move(entry, to: spot, ask: spot == .box)   // ただの並べ替えでは、許可を求めない
    }
    /// ⌘を押している間に、透明な窓を重ねる場所（左下が原点）。ほかのアプリのアイコンの上で、高さはメニューバーいっぱい。
    /// 動いているアプリを全部たずねるので、画面を止めないように別のところで読む。
    private func shieldFrames() async -> [CGRect] {
        grabbable = await Task.detached(priority: .userInitiated) { () -> [BarItem] in
            guard let mark = MenuBar.overflowFrame() else { return [] }
            return MenuBar.items().filter { $0.frame.midX > mark.maxX }
        }.value
        guard let screen = NSScreen.screens.first else { return [] }
        let bottom = min(screen.visibleFrame.maxY, screen.frame.maxY - 24)
        return grabbable.map { CGRect(x: $0.frame.minX, y: bottom, width: $0.frame.width, height: screen.frame.maxY - bottom) }
    }

    /// 箱からのドラッグ。メニューバーで離すと、その場所に出す。
    private func dragOut(_ entry: Shelf.Entry) {
        guard !drag.running, shelf.pressing == nil, !pressing else { return }
        let bar = shelf.shown()
        drag.start(from: NSEvent.mouseLocation, image: entry.glyph?.image(tint: tint), tint: tint, find: { [weak self] p in
            guard let self, self.inBar(p), !self.buttonFrame.insetBy(dx: 0, dy: -8).contains(p) else { return nil }
            return self.slot(p.x, in: bar)
        }, over: { [weak self] _ in self?.selection.dragging = self?.drag.running == true ? entry.id : nil },   // 絵が動き出してから、箱の中を薄くする
           tap: { [weak self] in self?.press(entry, right: false) },   // 押すときに手が少し動いただけなら、押したことにする
           drop: { [weak self] spot in self?.buttonView?.vanish(); self?.close(); Task { await self?.move(entry, to: spot) } })
    }

    private func inBar(_ p: NSPoint) -> Bool {
        guard let screen = NSScreen.screens.first, screen.frame.minX...screen.frame.maxX ~= p.x else { return false }
        return p.y > min(screen.visibleFrame.maxY, screen.frame.maxY - 24) - 4
    }
    /// その横の位置で離したら、どのアイコンの右に入るか。
    private func slot(_ x: CGFloat, in bar: [BarItem]) -> DragLoop.Target {
        let left = bar.last { $0.frame.midX < x }
        return .init(spot: .bar(after: left?.id), line: left?.frame.maxX ?? buttonFrame.maxX)
    }

    private func move(_ entry: Shelf.Entry, to spot: Shelf.Spot, ask: Bool = true) async {
        switch await shelf.move(entry, to: spot) {
        case .done: break
        case .needsAccess:
            let title = spot == .box ? "「\(entry.name)」をここからしまうには、許可が必要です" : "「\(entry.name)」を出すには、許可が必要です"
            let hint = spot == .box ? "⌘を押しながら「«」へドラッグすれば、許可なしでしまえます。\n\n" : "許可なしで出せるのは、最後にしまったものだけです。\n\n"
            if ask, await askAccess(title, hint) { await move(entry, to: spot, ask: false) }
        case .noRoom: tell("メニューバーに空きがありません", "ほかのアイコンを先にしまうと、「\(entry.name)」を出せます。")
        case .unnamed: tell("「\(entry.name)」はまだ動かせません", "macOS の並び順に、まだ載っていないアイコンです。「«」を右クリックして「macOS標準の表示で広げる」を選ぶと、本物を直接使えます。")
        case .failed: tell("「\(entry.name)」を動かせませんでした", "並びは元のままです。少し待ってから、もう一度動かしてください。")
        }
    }
    private func tell(_ title: String, _ text: String) {
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                NSApp.comeFront()
                let alert = NSAlert()
                alert.messageText = title
                alert.informativeText = text
                alert.runModal()
                self.goBack()
            }
        }
    }

    @objc private func checkUpdate() { close(); updater.check() }
    @objc private func toggleLogin() { Guide.System.mac.setLogin(!Guide.System.mac.opensAtLogin()); goBack() }
    /// 確認の窓を閉じたら、前面を元のアプリへ返す。案内が開いている間は、案内が前面のまま。
    private func goBack() { if guide == nil { NSApp.goBack() } }

    // MARK: 案内と許可

    /// 案内は「«」の下ではなく、ウインドウで出す。メニューバーがいっぱいだと、自分のボタンも「«」に畳まれて、箱を出す場所がない。
    @objc private func showGuide() {
        close()
        let guide = guide ?? GuideWindow(start: { [weak self] in
            let first = !UserDefaults.standard.bool(forKey: "started")
            self?.guide?.close()
            Task {
                // 前面が元のアプリへ返ってから、箱を出す（返る途中で出すと、箱がすぐ閉じる）
                for _ in 0..<25 where NSApp.isActive { try? await Task.sleep(for: .milliseconds(20)) }
                self?.open(tip: first)   // 出し入れのしかたを見せる
            }
        }, closed: { [weak self] in
            self?.guide = nil
            self?.shelf.refreshPermissions()
            if self?.shelf.trusted == true { UserDefaults.standard.set(true, forKey: "started") }
        })
        self.guide = guide
        guide.show()
    }
}

/// 前面のアプリをそのままにして、矢印キーや Esc を受け取る窓。
final class BoxPanel: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
    var onRight: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKey(event) { return }
        if event.type == .rightMouseDown { return onRight() }
        super.sendEvent(event)
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
