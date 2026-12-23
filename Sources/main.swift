import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: Shelf!
    private var box: BoxPanel!
    private var cover: NSPanel!      // 「«」の上に重ねて隠す、「⌄」のボタン
    private var veil: NSPanel!       // しまう間だけ、消えていくアイコンの上に重ねる背景
    private let cloth = CALayer()
    private var veilUse = 0, veilOffset: CGFloat?   // 「⌄」と一緒に動かすときの、「⌄」からのずれ
    private let selection = Selection()
    private var outside: Any?
    private var isOpen = false
    private var timer: Timer?, apps: NSKeyValueObservation?
    private let drag = DragLoop()
    private var listed: [Shelf.Entry] = []   // 「しまうアイコン」に並べたもの（左から）
    private var glide: Timer?, reading = false, movedAgain = false
    private var mark = CGRect.zero   // 「«」の場所（左上が原点）
    private var placed = CGRect.zero, backdropDue = Date.distantPast, unsettled = Date.distantPast, drawing = false, resting = false
    private var coverView: CoverView? { cover.contentView as? CoverView }

    func applicationDidFinishLaunching(_ note: Notification) {
        shelf = Shelf()
        box = BoxPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        dress(box, level: .popUpMenu)
        box.contentView = NSHostingView(rootView: BoxView(shelf: shelf, selection: selection,
            press: { [weak self] in self?.press($0, right: $1) },
            drag: { [weak self] in self?.dragOut($0) },
            grant: { [weak self] in self?.askPermissions() },
            grantIcons: { [weak self] in self?.askScreenCapture() },
            spread: { [weak self] in self?.spreadAll() }))
        box.onKey = { [weak self] in self?.key($0) ?? false }
        box.onRight = { [weak self] in self?.pressSelected(right: true) }
        cover = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        dress(cover, level: .statusBar)
        cover.contentView = CoverView { [weak self] in self?.clicked(right: $0) }

        veil = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        dress(veil, level: .statusBar)
        veil.ignoresMouseEvents = true
        veil.contentView = NSView()
        veil.contentView?.wantsLayer = true
        cloth.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull()]
        veil.contentView?.layer?.masksToBounds = true
        veil.contentView?.layer?.addSublayer(cloth)

        shelf.onClick = { [weak self] in self?.clicked(right: $0) }
        shelf.onButtonMoved = { [weak self] in self?.placeCover($0) }
        shelf.onBarShown = { [weak self] in self?.barShown($0) }
        shelf.onSlide = { [weak self] in
            guard let self else { return }
            switch $0 {
            case .out: self.castLeft()
            case .back(let width): self.cast(beside: self.mark, width: width)
            case .done: self.uncast()
            }
        }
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
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification] {
            workspace.addObserver(self, selector: #selector(backdropSoon), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(rest), name: name, object: nil)
        }
        for name in ["AppleInterfaceThemeChangedNotification", "com.apple.desktop", "com.apple.screenIsUnlocked"] {   // 明るさ、壁紙、ロックを外したとき
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(backdropSoon), name: .init(name), object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(close), name: NSWindow.didResignKeyNotification, object: box)
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        // メニューバーのアイコンを⌘ドラッグし始めたら、「⌄」にしまえるようにする
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard event.modifierFlags.contains(.command) else { return }
            MainActor.assumeIsolated { self?.dragFromBar() }
        }
        timer = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.shelf.track()
                MenuBar.watch { self?.barMoved() }
            }
        }
        timer?.tolerance = 0.1
        RunLoop.main.add(timer!, forMode: .modalPanel)

        // 初めて開いたときに「ログイン時に開く」をオンにする。あとで切ったら、そのままにする
        if !UserDefaults.standard.bool(forKey: "loginItemSet"), (try? SMAppService.mainApp.register()) != nil {
            UserDefaults.standard.set(true, forKey: "loginItemSet")
        }
        Task {
            try? await Task.sleep(for: .seconds(1))
            await shelf.rescan()
            if !shelf.trusted, !isOpen { open() }   // 許可がないと何もできないので、何をすればよいかを最初に見せる
        }
    }

    /// もう一度開いたら、箱を出す。
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { open(); return false }

    private func dress(_ panel: NSPanel, level: NSWindow.Level) {
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]   // Mission Control では、メニューバーと一緒に隠れる
    }

    // MARK: 読み直すきっかけ

    /// アイコンは、起動してしばらくたってから出るアプリもあるので、2回見る。
    private func appsLaunched(_ apps: [NSRunningApplication]) {
        // 起動した瞬間は、まだ名前が分からないことがある
        let apps = apps.filter { $0.bundleIdentifier?.hasPrefix("com.apple.") != true }
        guard !apps.isEmpty else { return }
        for delay in [2.0, 10] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { if apps.contains(where: { !$0.isTerminated && self.shelf.isUnknown($0) }) { self.rescanSoon(after: 0.5) } }
            }
        }
    }

    @objc private func screenChanged() { rescanSoon() }
    private func rescanSoon(after delay: Double = 2) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rescanNow), object: nil)
        perform(#selector(rescanNow), with: nil, afterDelay: delay)
    }
    @objc private func rescanNow() {
        // 箱やメニューを使っている間は、待つ
        if isOpen || drag.running || shelf.isSpread || !shelf.barShown || MenuBar.isBusy() { rescanSoon() } else { Task { await shelf.rescan() } }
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

    /// 全画面の動画などでメニューバーが隠れたら、一緒に隠れる。出てきたら、背景を撮り直してから出る。
    private func barShown(_ shown: Bool) {
        coverView?.backdrop = nil
        backdropDue = .distantPast
        if !shown { close(); placeCover(nil); veil.orderOut(nil) }
    }

    /// 隣のアイコンが増えたり減ったりして「«」が動き始めたら、すぐに追いかける。
    private func barMoved() {
        guard !reading else { movedAgain = true; return }
        guard cover.isVisible else { return }
        let start = CACurrentMediaTime()
        reading = true
        Task {
            if let mark = await MenuBar.findMark(), cover.isVisible { placeCover(mark.frame, since: start) }
            try? await Task.sleep(for: .milliseconds(100))
            reading = false
            if movedAgain { movedAgain = false; barMoved() }
        }
    }

    private func placeCover(_ mark: CGRect?, since start: Double = CACurrentMediaTime()) {
        guard let mark, let top = NSScreen.screens.first?.frame.maxY else { stopGliding(); placed = .zero; return cover.orderOut(nil) }
        let frame = CGRect(x: mark.minX - CoverView.margin, y: top - mark.maxY - 1, width: mark.width + CoverView.margin * 2, height: mark.height + 2)
        self.mark = mark
        cover.appearance = shelf.barAppearance   // メニューバーの文字の色（壁紙で変わる）に合わせる
        if placed != frame {   // 窓の位置は端数が丸められるので、頼んだ位置どうしで比べる
            placed = frame
            moveCover(to: frame, since: start)
        }
        // 背景の絵ができるまでは出さない（出すと、四角い地が見えてしまう）
        if !cover.isVisible, coverView?.backdrop != nil || !shelf.canSeeIcons { cover.orderFrontRegardless() }
        refreshBackdrop(mark)
    }

    /// 「⌄」を、macOS がアイコンを動かすのと同じ速さで動かす。初めて出すときは、その場に置く。
    private func moveCover(to frame: CGRect, since start: Double) {
        let from = cover.frame.minX
        guard cover.isVisible, coverView?.backdrop != nil, abs(from - frame.minX) > 1 else {
            stopGliding()
            cover.setFrame(frame, display: true)
            coverView?.alignBackdrop()
            return
        }
        glide?.invalidate()
        cover.setFrame(CGRect(origin: CGPoint(x: from, y: frame.minY), size: frame.size), display: true)
        glide = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                let time = CACurrentMediaTime() - start
                self.cover.setFrameOrigin(NSPoint(x: from + (frame.minX - from) * Layout.glide(time), y: frame.minY))
                if time > 0.55 {
                    self.stopGliding()
                    self.cover.setFrame(frame, display: true)
                }
                self.coverView?.alignBackdrop()
                if self.veil.isVisible { self.alignVeil() }
                if self.isOpen, self.shelf.pressing == nil { self.placeBox() }
            }
        }
        RunLoop.main.add(glide!, forMode: .common)
    }
    private func stopGliding() {
        glide?.invalidate()
        glide = nil
    }

    /// 後ろの「«」を消す背景を撮り直す。画面が変わったきっかけで撮り、念のため1分に1回も撮る。
    private func refreshBackdrop(_ mark: CGRect) {
        guard shelf.canSeeIcons else { coverView?.backdrop = nil; return }
        guard !drawing, !resting, Date() >= backdropDue else { return }
        drawing = true
        backdropDue = Date() + (Date() < unsettled ? 1.5 : 60)
        Task {
            let image = await MenuBar.backdrop(around: mark)
            drawing = false
            guard shelf.barShown else { return }
            guard let image else { backdropDue = Date() + 0.2; return }
            coverView?.backdrop = image
            if !cover.isVisible { placeCover(mark) }
        }
    }
    /// 切り替わる動きの途中を撮ってしまうことがあるので、少しあとにもう一度撮る。
    @objc private func backdropSoon() {
        resting = false
        (backdropDue, unsettled) = (Date() + 0.4, Date() + 2)
    }
    @objc private func rest() { resting = true }   // 画面が消えている間は撮らない

    /// 今のボタンの場所（左下が原点）
    private var buttonFrame: CGRect { cover.isVisible ? placed : shelf.ownButtonFrame }

    // MARK: 箱

    private func open() {
        shelf.refreshPermissions()
        selection.index = nil
        selection.squeezed = shelf.isSqueezed()
        guard placeBox() else { return }
        isOpen = true
        box.orderFrontRegardless()
        box.makeKey()
        coverView?.open = true
        withAnimation(.spring(duration: 0.24, bounce: 0.18)) { selection.shown = true }
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
    }

    /// 「⌄」の真下に置く。「⌄」が動いている途中なら、一緒に動く。
    @discardableResult
    private func placeBox() -> Bool {
        let c = cover.isVisible ? cover.frame : shelf.ownButtonFrame
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(c) }), let view = box.contentView else { return false }
        let size = view.fittingSize, shadow = BoxView.shadow
        let x = Layout.panelX(buttonMidX: c.midX, width: size.width, screen: (screen.frame.minX - shadow + 8)...(screen.frame.maxX + shadow - 8))
        box.setFrame(CGRect(x: x, y: c.minY - size.height + shadow - 6, width: size.width, height: size.height), display: true)
        return true
    }

    @objc private func close() {
        guard isOpen else { return }
        isOpen = false
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
        coverView?.open = false
        withAnimation(.easeOut(duration: 0.13)) { selection.shown = false } completion: { [weak self] in
            if self?.isOpen == false { self?.box.orderOut(nil) }   // 閉じかけでまた開いたら、消さない
        }
    }

    private func press(_ entry: Shelf.Entry, right: Bool) {
        guard shelf.pressing == nil else { return }
        let right = right || NSEvent.modifierFlags.contains(.control)
        Task { await shelf.press(entry, right: right) { close() } }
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
        default: return false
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
            menu.addItem(withTitle: "アイコンを読み直す", action: #selector(rescanFresh), keyEquivalent: "").target = self
            menu.addItem(withTitle: "macOS標準の表示で広げる", action: #selector(spreadAll), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "許可の画面を開く…", action: #selector(askPermissions), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "ログイン時に開く", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "MenuBarTuckを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        menu.popUp(positioning: nil, at: NSPoint(x: buttonFrame.minX + 5, y: buttonFrame.minY - 4), in: nil)
    }

    @objc private func allowMoving() { _ = askAccessNow("どのアイコンも出し入れするには、許可が必要です") }
    /// 確認の窓は、Task の中から直に出すと、閉じるまでほかの Task が止まり、「⌄」も動かなくなる。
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
        NSApp.activate()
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
            if hide, let item = MenuBar.item(id: entry.id, pid: entry.pid) { entry.glyph = await MenuBar.ink(of: item)?.glyph }
            await move(entry, to: hide ? .box : .bar(after: nil))
        }
    }

    // MARK: ドラッグ

    private var tint: NSColor { shelf.barAppearance?.isDark ?? true ? .white : .black }

    /// メニューバーの⌘ドラッグ。「⌄」（とその左）で離すとしまい、ほかの場所では並べ替える。
    private func dragFromBar() {
        guard inBar(NSEvent.mouseLocation) else { return }
        let bar = shelf.shown(), x = NSEvent.mouseLocation.x
        guard shelf.barShown, let index = bar.firstIndex(where: { ($0.frame.minX...$0.frame.maxX).contains(x) }) else { return }
        let item = bar[index], before = index > 0 ? bar[index - 1].id : nil
        let mark = mark, early = Task { await MenuBar.ink(of: item) }
        let others = bar.filter { $0.id != item.id }
        drag.start(image: nil, tint: tint, find: { [weak self] p in
            guard let self, self.inBar(p) else { return nil }
            if p.x < self.buttonFrame.maxX { return .init(spot: .box) }
            let spot = self.slot(p.x, in: others).spot
            return spot == .bar(after: before) ? nil : .init(spot: spot)   // 元の場所なら、何もしない
        }, over: { [weak self] in
            self?.coverView?.targeted = $0 == .box
            if self?.drag.running == false { Task { try? await Task.sleep(for: .seconds(1.5)); await self?.shelf.keepOrder() } }
        },
           drop: { [weak self] spot in
            if spot == .box { self?.cast(beside: mark, width: item.frame.width) }
            Task { await self?.settle(item, at: spot, early: await early.value) }
        })
    }
    /// 標準の⌘ドラッグが、離したところに落ち着くのを待ってから動かす。
    private func settle(_ item: BarItem, at spot: Shelf.Spot, early: Ink? = nil) async {
        defer { uncast() }
        var entry = Shelf.Entry(id: item.id, pid: item.pid, name: item.name, width: item.frame.width, glyph: nil)
        try? await Task.sleep(for: .milliseconds(spot == .box ? 300 : 500))
        if spot == .box {
            // 箱に並べる絵。ドラッグの前後は macOS が縮めたり薄くしたりするので、つかんだときと離したあとの、はっきり写っているほうを使う
            var late: Ink?
            if let now = MenuBar.item(id: item.id, pid: item.pid) { late = await MenuBar.ink(of: now) }
            entry.glyph = [early, late].compactMap { $0 }.max { $0.amount < $1.amount }?.glyph
        } else {
            let bar = shelf.shown()
            if let now = bar.firstIndex(where: { $0.id == entry.id }), spot == .bar(after: now > 0 ? bar[now - 1].id : nil) { return }   // macOS が、もう並べ替えている
        }
        await move(entry, to: spot, ask: spot == .box)   // ただの並べ替えでは、許可を求めない
    }

    /// 離したアイコンは「⌄」の隣に一度戻ってくる。背景の絵を重ねて、すぐに吸い込まれたように見せる。
    private func cast(beside mark: CGRect, width: CGFloat) {
        // その間「«」が左へずれるので、左にも広げておく（左はいつも空いている）。右どなりのアイコンにはかけない
        lay(from: mark.minX - width - 24, to: mark.maxX + 4 + Layout.slot(width: width), follows: false)
    }
    /// 出すアイコンは、左の隠れたところから「⌄」の後ろを通ってくる。「⌄」から出てくるように、左側を隠す。
    private func castLeft() { lay(from: mark.minX - 70, to: mark.maxX + 3, follows: true) }

    private func lay(from left: CGFloat, to right: CGFloat, follows: Bool) {
        guard cover.isVisible, let backdrop = coverView?.backdrop, let top = NSScreen.screens.first?.frame.maxY else { return }
        veilUse += 1
        veilOffset = follows ? left - cover.frame.minX : nil
        let size = CGSize(width: right - left, height: backdrop.area.height)
        cloth.contents = backdrop.image
        veil.contentView?.layer?.mask = CoverView.band(in: CGRect(origin: .zero, size: size), half: 10)
        veil.setFrame(CGRect(origin: CGPoint(x: left, y: top - size.height), size: size), display: true)
        alignVeil()
        veil.order(.below, relativeTo: cover.windowNumber)
    }
    private func alignVeil() {
        guard let backdrop = coverView?.backdrop, let top = NSScreen.screens.first?.frame.maxY else { return }
        if let veilOffset { veil.setFrameOrigin(NSPoint(x: cover.frame.minX + veilOffset, y: veil.frame.minY)) }
        cloth.frame = backdrop.frame(in: veil.frame, top: top)
    }
    private func uncast() {
        let use = veilUse
        Task {
            try? await Task.sleep(for: .milliseconds(600))   // 「⌄」が動き終わるまで
            if use == veilUse { veil.orderOut(nil) }   // 続けて使われていたら、そのままにする
        }
    }

    /// 箱からのドラッグ。メニューバーで離すと、その場所に出す。
    private func dragOut(_ entry: Shelf.Entry) {
        guard !drag.running, shelf.pressing == nil else { return }
        selection.dragging = entry.id
        let bar = shelf.shown()
        drag.start(image: entry.glyph, tint: tint, find: { [weak self] p in
            guard let self, self.inBar(p), !self.buttonFrame.insetBy(dx: 0, dy: -8).contains(p) else { return nil }
            return self.slot(p.x, in: bar)
        }, over: { [weak self] _ in if self?.drag.running == false { self?.selection.dragging = nil } },
           drop: { [weak self] spot in self?.close(); Task { await self?.move(entry, to: spot) } })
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
        let leaving = spot != .box && shelf.entries.contains { $0.id == entry.id }
        if leaving { castLeft() }
        let result = await shelf.move(entry, to: spot)
        if leaving { uncast() }
        switch result {
        case .done: break
        case .needsAccess:
            uncast()   // 確認の窓を出している間、背景の絵でアイコンを隠したままにしない
            let title = spot == .box ? "「\(entry.name)」をここからしまうには、許可が必要です" : "「\(entry.name)」を出すには、許可が必要です"
            let hint = spot == .box ? "⌘を押しながら「⌄」へドラッグすれば、許可なしでしまえます。\n\n" : "許可なしで出せるのは、最後にしまったものだけです。\n\n"
            if ask, await askAccess(title, hint) { await move(entry, to: spot, ask: false) }
        case .noRoom: uncast(); tell("メニューバーに空きがありません", "ほかのアイコンを先にしまうと、「\(entry.name)」を出せます。")
        case .unnamed: uncast(); tell("「\(entry.name)」はまだ動かせません", "macOS の並び順に、まだ載っていないアイコンです。「⌄」を右クリックして「macOS標準の表示で広げる」を選ぶと、本物を直接使えます。")
        case .failed: uncast(); tell("「\(entry.name)」を動かせませんでした", "並びは元のままです。少し待ってから、もう一度動かしてください。")
        }
    }
    private func tell(_ title: String, _ text: String) {
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                NSApp.activate()
                let alert = NSAlert()
                alert.messageText = title
                alert.informativeText = text
                alert.runModal()
            }
        }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSApp.activate(); NSAlert(error: error).runModal() }
    }

    // MARK: 許可

    /// 一度断ると macOS は確認を出さないので、設定の画面も開く。許可は、開き直したあとに効く。
    private func askScreenCapture() {
        close()
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }

    @objc private func askPermissions() {
        close()
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        CGRequestScreenCaptureAccess()
        Task { while !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(2)) }; await shelf.rescan() }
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
