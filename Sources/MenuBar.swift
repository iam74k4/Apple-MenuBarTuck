import AppKit
import ApplicationServices
import ScreenCaptureKit

/// ほかのアプリがメニューバーに出しているアイコン1個。
struct BarItem: Identifiable, Equatable {
    let id: String          // 識別子#番号
    let pid: pid_t
    let name: String
    let frame: CGRect       // 左上が原点の画面座標
}

enum MenuBar {
    /// 今メニューバーに見えているアイコン（左から）。畳まれているものは含まれない（macOS が一覧から外すため）。
    static func items() -> [BarItem] {
        NSWorkspace.shared.runningApplications.flatMap { app -> [BarItem] in
            // Apple のものは、並べ替えられる入力ソースだけを扱う
            guard app.processIdentifier != getpid(), app.activationPolicy != .prohibited, let bundle = app.bundleIdentifier,
                  !bundle.hasPrefix("com.apple.") || bundle == "com.apple.TextInputMenuAgent" else { return [] }
            return items(of: app, bundle: bundle)
        }.sorted { $0.frame.minX < $1.frame.minX }
    }

    static func item(id: String, pid: pid_t) -> BarItem? {
        guard let app = NSRunningApplication(processIdentifier: pid), let bundle = app.bundleIdentifier else { return nil }
        return items(of: app, bundle: bundle).first { $0.id == id }
    }

    /// 部品の一覧を返せる状態か。固まっているアプリや、起動の途中のアプリは false。
    static func responds(_ pid: pid_t) -> Bool { ask(pid, kAXRoleAttribute) != nil }

    /// アプリに、部品を1つたずねる。固まっているアプリは0.25秒であきらめ、返事が戻るまでは聞かない。
    private static func ask(_ pid: pid_t, _ key: String) -> CFTypeRef? {
        guard !silent.contains(pid) else { return nil }
        let (value, waited) = ask(pid, key, limit: 0.25)
        if waited { silent.add(pid) }
        return value
    }
    /// waited は、時間いっぱい待っても返事がなかったとき。起動の途中や、もう終わったアプリは、すぐに断られるので false。
    private static func ask(_ pid: pid_t, _ key: String, limit: Float) -> (value: CFTypeRef?, waited: Bool) {
        let root = AXUIElementCreateApplication(pid), start = ContinuousClock.now
        AXUIElementSetMessagingTimeout(root, limit)
        let value = copy(root, key)
        return (value, value == nil && ContinuousClock.now - start > .seconds(Double(limit) * 0.8))
    }
    private static let silent = Silent { !ask($0, kAXRoleAttribute, limit: 1).waited }
    /// アプリがメニューバーに出しているアイコン。
    private static func icons(of pid: pid_t) -> [AXUIElement]? {
        guard let bar = ask(pid, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        return copy(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement]
    }

    private static func items(of app: NSRunningApplication, bundle: String) -> [BarItem] {
        (icons(of: app.processIdentifier) ?? []).enumerated().compactMap { index, element in
            guard let frame = frame(of: element), frame.width > 0 else { return nil }
            return BarItem(id: "\(bundle)#\(index)", pid: app.processIdentifier,
                           name: bundle == "com.apple.TextInputMenuAgent" ? "入力ソース" : app.localizedName ?? bundle, frame: frame)
        }
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] { copy(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }

    /// アイコンそのもの。畳まれると使えなくなるので、広げている間だけ使う。
    static func element(id: String, pid: pid_t) -> AXUIElement? {
        guard let index = id.split(separator: "#").last.flatMap({ Int($0) }), let icons = icons(of: pid) else { return nil }
        return icons.indices.contains(index) ? icons[index] : nil
    }

    static func copy(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let p = copy(element, kAXPositionAttribute), let s = copy(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    // MARK: 標準の「«」

    private static func agentChildren() -> [AXUIElement] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else { return [] }
        let root = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        guard let bar = copy(root, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        return children(bar as! AXUIElement)
    }
    private static func overflow(expanded: Bool) -> AXUIElement? {
        let id = expanded ? "menu-bar-overflow-indicator-expanded" : "menu-bar-overflow-indicator"
        return agentChildren().first { copy($0, kAXIdentifierAttribute) as? String == id }
    }

    /// 標準の「«」の場所（左上が原点）。畳まれたものがないときは nil。expanded は、広げたあとの「»」のほう。
    static func overflowFrame(expanded: Bool = false) -> CGRect? { overflow(expanded: expanded).flatMap(frame) }

    struct Mark { let frame: CGRect, expanded: Bool }
    /// 画面の動きを止めずに読む。macOS がアイコンを並べ直している間は、返事に0.1秒ほどかかるため。
    static func findMark() async -> Mark? {
        await Task.detached(priority: .userInitiated) {
            overflowFrame().map { Mark(frame: $0, expanded: false) } ?? overflowFrame(expanded: true).map { Mark(frame: $0, expanded: true) }
        }.value
    }

    /// 画面のロック中か、消えている間。「«」の場所を聞いても答えが返らないので、しまったものがないように見えてしまう。
    static var isAway: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool == true || session?[kCGSessionOnConsoleKey] as? Bool == false || CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }
    /// メニューバーが画面に出ているか。隠れている間は、本体の窓が画面の外へ出るか、macOS が上に黒い帯をかぶせる（ノッチのある画面の全画面）。
    static func isShown() -> Bool {
        guard !isAway else { return false }
        let windows = windows(), level = Int(CGWindowLevelForKey(.mainMenuWindow))
        let bands = windows.filter { $0.owner == "MenuBarAgent" && $0.layer > level }
        return windows.contains { bar in bar.layer == level && bar.owner == "Window Server" && bar.frame.minY >= 0 && !bands.contains { $0.frame.contains(bar.frame) } }
    }
    /// 前面のアプリのメニューの右端。
    static func menusEnd() -> CGFloat {
        guard let app = NSWorkspace.shared.menuBarOwningApplication,
              let bar = ask(app.processIdentifier, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return 0 }
        return children(bar as! AXUIElement).last.flatMap(frame)?.maxX ?? 0
    }

    /// 「«」「»」を押す。マウスを使わないので、上に何か重なっていても押せて、ポインタも動かない。
    static func pressOverflow(expanded: Bool) {
        if let mark = overflow(expanded: expanded) { AXUIElementPerformAction(mark, kAXPressAction as CFString) }
    }

    /// メニューバーの中が動き始めた瞬間に呼ばれる。macOS の部品が開き直されたら、見張り直す。
    @MainActor
    static func watch(_ moved: @escaping @MainActor () -> Void) {
        onMove = moved
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first, agent.processIdentifier != watched else { return }
        var made: AXObserver?
        AXObserverCreate(agent.processIdentifier, { _, _, _, _ in MainActor.assumeIsolated { MenuBar.onMove() } }, &made)
        guard let made, AXObserverAddNotification(made, AXUIElementCreateApplication(agent.processIdentifier), kAXMovedNotification as CFString, nil) == .success else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
        (observer, watched) = (made, agent.processIdentifier)
    }
    @MainActor private static var onMove: @MainActor () -> Void = {}
    @MainActor private static var observer: AXObserver?
    @MainActor private static var watched: pid_t = 0

    // MARK: 本物を押す

    /// 本物のクリックを送り、ポインタは元の場所へ戻す。箱と重ならないように、アイコンの上のほうを押す。
    /// そこにあるのがそのアイコンでなければ、押さずに false を返す（隣や、後ろの窓を押さないため）。
    static func click(_ item: BarItem, right: Bool) -> Bool {
        let point = CGPoint(x: item.frame.midX, y: item.frame.minY + min(6, item.frame.height / 2))
        var found: AXUIElement?, owner: pid_t = 0
        guard isShown(), AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &found) == .success, let found,
              AXUIElementGetPid(found, &owner) == .success, owner == item.pid else { return false }
        let back = CGEvent(source: nil)?.location
        for type in right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: right ? .right : .left)?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
        if let back { CGWarpMouseCursorPosition(back) }
        return true
    }

    /// 画面に出ている窓。
    struct Window { let number: Int, pid: pid_t, owner: String, layer: Int, frame: CGRect }
    static func windows() -> [Window] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap {
            guard let number = $0[kCGWindowNumber as String] as? Int, let pid = $0[kCGWindowOwnerPID as String] as? pid_t, let layer = $0[kCGWindowLayer as String] as? Int,
                  let bounds = $0[kCGWindowBounds as String], let frame = CGRect(dictionaryRepresentation: bounds as! CFDictionary) else { return nil }
            return Window(number: number, pid: pid, owner: $0[kCGWindowOwnerName as String] as? String ?? "", layer: layer, frame: frame)
        }
    }

    /// 何かを押している途中や、メニューが開いている間は、並びを動かさない（閉じてしまうため）。
    /// メニューと同じ高さに、ずっと窓を出しているアプリもある。1分たっても残っているものは、メニューとはみなさない。
    @MainActor static func isBusy() -> Bool {
        let windows = windows(), menus = windows.filter { $0.layer == Int(CGWindowLevelForKey(.popUpMenuWindow)) }
        seen = Dictionary(uniqueKeysWithValues: menus.map { ($0.number, seen[$0.number] ?? Date()) })
        return NSEvent.pressedMouseButtons != 0 || menus.contains { $0.pid == getpid() || Date().timeIntervalSince(seen[$0.number]!) < 60 } || inOverview(windows)
    }
    @MainActor private static var seen: [Int: Date] = [:]
    /// Mission Control の途中か。メニューバーが隠れたり動いたりするので、並びを読めない。
    /// 「デスクトップを表示」の覆い（層18）は別。メニューバーはふだんどおり使えるので、待たない。
    static func inOverview(_ windows: [Window] = windows()) -> Bool {
        let width = NSScreen.screens.first?.frame.width ?? 0
        return windows.contains { $0.owner == "WindowManager" && $0.layer > 10 && $0.layer != 18 && $0.frame.width >= width }
    }

    // MARK: 絵

    /// アイコンの並びを撮ったもの。どこにも保存しない。
    struct Shot { let items: [BarItem], image: CGImage, area: CGRect }

    /// 動きが止まるのを待って撮る。位置は動き出す前から行き先が返るので、位置だけでは止まったと分からない。
    /// 着くまで約0.8秒かかる。続けて2枚が同じになったら、止まったとみなす。
    @MainActor
    static func shoot(_ items: () -> [BarItem]) async -> Shot? {
        try? await Task.sleep(for: .milliseconds(750))
        var last: Data?
        for _ in 0..<12 {
            let now = items()
            guard let first = now.first else { return nil }
            let area = now.dropFirst().reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -4, dy: 0)
            guard let image = await soon({ try? await SCScreenshotManager.captureImage(in: area) }) else { return nil }
            let data = image.dataProvider?.data as Data?
            if data == last { return Shot(items: now, image: image, area: area) }
            last = data
            try? await Task.sleep(for: .milliseconds(70))
        }
        return nil   // 動き続けているときは、次の機会に撮る
    }

    /// 今見えているアイコン1つの絵。しまった直後の箱の中に使う。
    @MainActor
    static func glyph(of item: BarItem) async -> Glyph? {
        let area = item.frame.insetBy(dx: -4, dy: 0)
        guard let image = await soon({ await capture(area) }) else { return nil }
        return glyphs(from: [Shot(items: [item], image: image, area: area)])[item.id]
    }

    /// 2秒で返ってこなければ、あきらめる。macOS が画面収録の確認の窓を出したときなど、待ち続けると何も操作できなくなる。
    @MainActor
    private static func soon(_ shoot: @escaping () async -> CGImage?) async -> CGImage? {
        await withCheckedContinuation { done in
            var waiting = true
            func finish(_ image: CGImage?) { if waiting { waiting = false; done.resume(returning: image) } }
            Task { finish(await shoot()) }
            Task { try? await Task.sleep(for: .seconds(2)); finish(nil) }
        }
    }

    /// メニューバーに重なる窓（自分のボタンや、ドラッグ中の絵）を除いて撮る。
    private static func capture(_ area: CGRect) async -> CGImage? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.frame.intersects(area) }) else { return nil }
        let bar = Int(CGWindowLevelForKey(.mainMenuWindow))
        let hidden = content.windows.filter { $0.windowLayer > bar && $0.frame.height < 60 }
        let filter = SCContentFilter(display: display, excludingWindows: hidden)
        let config = SCStreamConfiguration(), scale = CGFloat(filter.pointPixelScale)
        config.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        config.width = Int(area.width * scale)
        config.height = Int(area.height * scale)
        config.showsCursor = false
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// 違う場所で撮ったものを重ねて、アイコンの絵だけを取り出す。
    /// 背景との差のうち小さいほうを取ると、場所ごとに違う壁紙の模様は消えて、どちらにもあるアイコンだけが残る。
    static func glyphs(from shots: [Shot]) -> [String: Glyph] {
        var marks: [String: Ink] = [:]
        for shot in shots {
            let scale = CGFloat(shot.image.width) / shot.area.width
            for item in shot.items {
                let size = CGSize(width: (max(22, min(item.frame.width, 120)) * scale).rounded(), height: (22 * scale).rounded())
                let origin = CGPoint(x: ((item.frame.midX - shot.area.minX) * scale - size.width / 2).rounded(),
                                     y: ((item.frame.midY - shot.area.minY) * scale - size.height / 2).rounded())
                guard let image = shot.image.cropping(to: CGRect(origin: origin, size: size)), let ink = Ink(image, scale: scale) else { continue }
                marks[item.id] = marks[item.id].map { $0.common(with: ink) } ?? ink
            }
        }
        return marks.compactMapValues(\.glyph)
    }
}
