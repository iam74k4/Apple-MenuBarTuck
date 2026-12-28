import AppKit
import Observation

/// 区切りを1つ持ち、その左にあるアイコンをしまう・読む・押す。
/// ふだんは区切りを広げて、左側を macOS の「«」に畳ませている。
@MainActor @Observable
final class Shelf {
    struct Entry: Identifiable { let id: String; let pid: pid_t; let name: String; let width: CGFloat; var glyph: Glyph? }

    private(set) var entries: [Entry] = []          // メニューバーの並び順
    private(set) var trusted = AXIsProcessTrusted()
    private(set) var canSeeIcons = CGPreflightScreenCaptureAccess()
    private(set) var pressing: String?              // 押されて、メニューが出るのを待っているもの

    /// 「«」の場所が変わったとき（nil は、出ていない）
    @ObservationIgnored var onButtonMoved: (CGRect?) -> Void = { _ in }
    /// 「«」がないときに出す自分のボタンが押されたとき（true は右クリック）
    @ObservationIgnored var onClick: (Bool) -> Void = { _ in }
    /// 写しのメニューを出す場所
    @ObservationIgnored var menuPoint: () -> NSPoint = { NSEvent.mouseLocation }
    /// メニューバーそのものが隠れたとき
    @ObservationIgnored var onBarHidden: () -> Void = {}

    @ObservationIgnored private var divider: NSStatusItem!
    @ObservationIgnored private(set) var busy = false
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var missed = 0
    @ObservationIgnored private(set) var barShown = true
    @ObservationIgnored private var spread: Date?     // 標準の「«」が、キーボードなどから開かれた時刻
    @ObservationIgnored private(set) var holding = false   // 出したアイコンの窓が閉じるのを待っている
    @ObservationIgnored private var letGo = false
    @ObservationIgnored private var chased = CGRect.zero   // 最後に追いかけた「«」の場所
    @ObservationIgnored private var looking = false
    @ObservationIgnored private var peeking = false
    @ObservationIgnored private(set) var hasRead = false   // 開いてから、一度は読んだか
    @ObservationIgnored private var first: Task<Void, Never>?
    @ObservationIgnored private var aside: [String]?       // 標準の「»」が開かれたとき、右に出ていたもの
    @ObservationIgnored private var healed = false   // しまい直しを見たか
    @ObservationIgnored private var lastFix = Date.distantPast
    @ObservationIgnored private var fixes = 0
    @ObservationIgnored private var glyphs: [String: Glyph] = [:]
    @ObservationIgnored private var lost: [String] = []   // しまったはずなのに、見つからないもの
    @ObservationIgnored private var unnamed: Set<String> = []   // 並び順の表での名前が分からないもの
    @ObservationIgnored private var spilled: Set<String> = []   // ノッチの右に出しきれないと分かったもの

    init() {
        let d = UserDefaults.standard
        let name = d.string(forKey: "divider") ?? "divider"
        // 前と違う場所から開くと（新しい版への入れ替えなど）、macOS は並び順の表ではなく、設定の数字で場所を決める。古い数字だと、隣のアイコンまでしまわれる
        let now = BarOrder.table()?[BarOrder.key(Bundle.main.bundleIdentifier ?? "", name)]
        makeDivider(name, position: now ?? d.object(forKey: Self.key(name)) as? Double ?? 378)
    }

    // MARK: 区切り

    private static func key(_ name: String) -> String { "NSStatusItem Preferred Position \(name)" }

    private func makeDivider(_ name: String, position: Double, using item: NSStatusItem? = nil) {
        UserDefaults.standard.set(position, forKey: Self.key(name))
        UserDefaults.standard.set(name, forKey: "divider")
        divider = item ?? Self.makeItem(name)
        divider.button?.target = self
        divider.button?.action = #selector(clicked)
        divider.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }
    private static func makeItem(_ name: String, width: CGFloat = Layout.thin) -> NSStatusItem {
        let item = NSStatusBar.system.statusItem(withLength: width)
        item.autosaveName = name
        return item
    }
    @objc private func clicked() { onClick(NSApp.currentEvent?.type == .rightMouseDown) }

    private var dividerFrame: CGRect { divider.button?.window?.frame ?? .zero }
    private var edge: CGFloat { dividerFrame.maxX }
    private var isWide: Bool { divider.length > Layout.ownButton }
    private var leftLimit: CGFloat {
        guard let screen = divider.button?.window?.screen ?? NSScreen.main else { return 0 }
        return screen.auxiliaryTopRightArea?.minX ?? screen.frame.midX
    }
    var ownButtonFrame: CGRect { dividerFrame }
    var barAppearance: NSAppearance? { divider.button?.effectiveAppearance }

    /// しまうものがなく「«」も出ていないときだけ、区切り自身がボタンになる。
    private func showOwnButton(_ show: Bool) {
        guard show != (divider.button?.image != nil) else { return }
        divider.button?.image = show ? NSImage(systemSymbolName: "chevron.backward.2", accessibilityDescription: nil) : nil   // 標準の「«」と同じ記号
        divider.button?.setAccessibilityLabel(show ? "しまったアイコンを表示" : nil)
        divider.length = show ? Layout.ownButton : Layout.thin
    }

    // MARK: 見張る

    func refreshPermissions() { trusted = AXIsProcessTrusted(); canSeeIcons = CGPreflightScreenCaptureAccess() }

    func track() {
        guard !busy, !looking else { return }
        let shown = MenuBar.isShown()
        if shown != barShown { barShown = shown; missed = 0; if !shown { onBarHidden() } }
        guard shown else {
            // 隠れている間は触らない。上の端にポインタが来たら出てくるところなので、細かく見る
            if !peeking, NSEvent.mouseLocation.y > (NSScreen.screens.first?.frame.maxY ?? 0) - 60 {
                peeking = true   // 重ねて頼むと、見に行く回数が増え続ける
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { MainActor.assumeIsolated { self.peeking = false; self.track() } }
            }
            return
        }
        looking = true
        Task {
            let mark = trusted ? await MenuBar.findMark() : nil
            looking = false
            if !busy { follow(mark) }
        }
    }
    private func follow(_ mark: MenuBar.Mark?) {
        if let mark, mark.expanded {
            // 標準の「»」が出ている。キーボードや VoiceOver から開かれたものなので、使い終わるまで触らない
            missed = 0
            onButtonMoved(mark.frame)
            learnOrder()
            let since = spread ?? Date()
            spread = since
            aside = aside ?? shown().map(\.id)
            if Date().timeIntervalSince(since) > 30, !NSWorkspace.shared.isVoiceOverEnabled, !MenuBar.isBusy() { Task { await fold() } }
            return
        }
        spread = nil
        // 読み取りは、ときどき空振りする。続けて3回なかったら、本当にないとみなす
        missed = mark == nil ? missed + 1 : 0
        if mark == nil, isWide, missed < 3 { return }
        onButtonMoved(mark?.frame)
        if entries.isEmpty { showOwnButton(mark == nil) }
        // しまえていない、またはしまうものを知らないまま「«」が出ているなら、やり直す
        let wrong = trusted && (entries.isEmpty ? mark != nil : mark == nil || !isWide)
        if !wrong { fixes = 0 }
        if wrong {
            // だめなら、だんだん間をあける
            guard Date().timeIntervalSince(lastFix) > 8 * pow(2, Double(min(fixes, 6))), !MenuBar.isBusy() else { return }
            lastFix = Date()
            fixes += 1
            Task { hasRead ? await rescan() : await ready() }
        } else if let mark, isWide, !isBeside(mark.frame) || aside != nil, !MenuBar.isBusy() {
            Task { await fold() }   // 右側のアイコンが減って幅が足りなくなったか、標準の「»」が閉じられた
        }
    }
    var isSpread: Bool { spread != nil }

    /// 標準の「»」を閉じて、幅を合わせ直す。
    func fold() async {
        guard await begin() else { return }
        let tucked = await hide(patience: 2)
        spread = nil
        var isShort = false
        if tucked, let aside {   // 広げている間に⌘ドラッグで出し入れされていたら、箱を合わせる
            let now = Set(shown().map(\.id))
            entries.removeAll { now.contains($0.id) }
            isShort = aside.contains { id in !now.contains(id) && !entries.contains { $0.id == id } && Self.isRunning(id) }
        }
        aside = nil
        end()
        if isShort { await rescan() }
    }
    /// 標準の「«」を開いて、畳まれているものを全部左に出す。
    func spreadAll() async {
        guard await begin() else { return }
        divider.length = Layout.thin
        await settle()
        if await expand() { spread = Date(); onButtonMoved(MenuBar.overflowFrame(expanded: true)) }
        end()
    }
    /// 前面のアプリのメニューがノッチの右まで来て、ふだん出ているアイコンまで畳まれているか。
    func isSqueezed() -> Bool {
        let end = MenuBar.menusEnd()
        guard end > leftLimit, let mark = MenuBar.overflowFrame() else { return false }
        return mark.minX - end < 48
    }
    /// 出したアイコンの窓を待つのをやめて、戻し終わるまで待つ。
    func release() async {
        letGo = true
        for _ in 0..<60 where busy { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// 前の操作が終わるのを待って、始める。
    private func begin() async -> Bool {
        for _ in 0..<80 where busy { try? await Task.sleep(for: .milliseconds(50)) }
        guard !busy else { return false }
        (busy, chased) = (true, .zero)
        return true
    }
    private func end() { busy = false; missed = 0; track() }
    /// しまっているものを覚える。今は開いていないアプリの分も、そのまま残す。
    private func remember() {
        let d = UserDefaults.standard
        let old = d.stringArray(forKey: "hidden") ?? []
        // 見つからないものは、3回探すまでは忘れない。後ろに足すと、途中で終わったときに、次に開いたときの並びが変わる
        d.set(Layout.fill(entries.map(\.id), with: old.filter { lost.contains($0) || !Self.isRunning($0) }, as: old), forKey: "hidden")
    }

    // MARK: しまう・広げる

    /// 区切りを広げてしまう。幅が合わないと無視されるので、「«」が出るまで少しずつ狭める。
    /// 区切りの左に何もなければ false。
    private func hide(patience: Int = 30) async -> Bool {
        await quiet()
        await collapse()   // 標準の「»」が出ている間は、広げても畳まれない
        if !isWide, MenuBar.overflowFrame() == nil, hiddenItems().isEmpty { return false }
        // 並べ直しには1秒ほどかかることがある。待たずに細くすると、しまったものが全部出てしまう
        for _ in 0..<patience where isWide {
            chase()
            if await isTucked() { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        if isWide, await tryLength(Layout.hidingLength(edge: edge, leftLimit: leftLimit)) { return true }
        await quiet()   // 途中で Mission Control が開いて読めなかっただけなら、細くしない
        if isWide, await isTucked() { return true }
        showOwnButton(false)
        divider.length = Layout.thin
        await settle()
        let full = Layout.hidingLength(edge: edge, leftLimit: leftLimit)
        for trim in stride(from: CGFloat(0), through: 60, by: 12) where full - trim > Layout.ownButton {
            if await tryLength(full - trim) { return true }
        }
        divider.length = Layout.thin
        return false
    }
    /// 並びを書き換えたときは、「«」が動いた知らせが来ない。ボタンが遅れないように、見に行って追いかける。
    private func chase() {
        guard let now = MenuBar.overflowFrame() ?? MenuBar.overflowFrame(expanded: true), now != chased else { return }
        chased = now
        onButtonMoved(now)
    }
    /// 並びの書き換えが効き始めるのを待つ。
    private func takeEffect() async {
        for _ in 0..<6 {
            try? await Task.sleep(for: .milliseconds(20))
            chase()
        }
    }
    private func tryLength(_ length: CGFloat) async -> Bool {
        divider.length = length
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(30))
            if await isTucked() { onButtonMoved(MenuBar.overflowFrame()); return true }
        }
        return false
    }
    private func isTucked() async -> Bool {
        guard let mark = MenuBar.overflowFrame(), isBeside(mark) else { return false }
        return !MenuBar.items().contains { Layout.isHidden(itemMidX: $0.frame.midX, edge: edge) }
    }
    /// Mission Control が終わるのを待つ。
    private func quiet() async {
        guard MenuBar.inOverview() else { return }
        while MenuBar.inOverview() { try? await Task.sleep(for: .milliseconds(200)) }
        try? await Task.sleep(for: .milliseconds(800))   // メニューバーが戻って落ち着くまで
    }
    /// うまく畳まれていれば、「«」は区切りの右端に重なる。離れていれば、区切りの空きがそのまま見えている。
    private func isBeside(_ mark: CGRect) -> Bool { abs(mark.maxX - edge) < 8 }

    /// 区切りの位置が落ち着くのを待つ。
    private func settle() async {
        var last = CGRect.zero, same = 0
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(20))
            same = dividerFrame == last && edge > leftLimit ? same + 1 : 0
            last = dividerFrame
            if same >= 4 { return }
        }
    }

    /// 「«」を押して、しまったものを左に出す。「»」は「«」と同じ場所に出る。
    /// 畳まれたアイコンは読むことも押すこともできないので、使う一瞬だけ広げる。
    private func expand() async -> Bool {
        for _ in 0..<3 {
            if MenuBar.overflowFrame(expanded: true) != nil { return true }
            guard MenuBar.overflowFrame() != nil else {   // 全部並びきっていて、「«」そのものがない
                try? await Task.sleep(for: .milliseconds(60))
                continue
            }
            MenuBar.pressOverflow(expanded: false)
            for _ in 0..<30 {
                if MenuBar.overflowFrame(expanded: true) != nil { return true }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        return false
    }
    private func collapse() async {
        for _ in 0..<3 {
            guard MenuBar.overflowFrame(expanded: true) != nil else { return }
            MenuBar.pressOverflow(expanded: true)
            for _ in 0..<30 where MenuBar.overflowFrame(expanded: true) != nil { try? await Task.sleep(for: .milliseconds(10)) }
        }
    }

    // MARK: 読み直す

    /// しまったものを読み直す。知っているものだけなら、見た目はほとんど変わらない。
    /// fresh にすると、絵も撮り直す。
    func rescan(fresh: Bool = false) async {
        refreshPermissions()
        while MenuBar.isAway { try? await Task.sleep(for: .seconds(1)) }
        guard trusted, await begin() else { return }
        if fresh { glyphs = [:]; spilled = []; unnamed = [] }
        liftSystemIcons()
        if await hide() {
            if await expand() { await read(fresh: fresh) }
            await collapse()
            _ = await hide()
        } else if MenuBar.isShown(), !MenuBar.isBusy(), MenuBar.overflowFrame() == nil, hiddenItems().isEmpty { (entries, lost) = ([], missing(from: [])) }   // 読めなかっただけなら、消さない
        await tuckBack()
        (hasRead, aside) = (true, nil)
        end()
        // 起動した直後などは、読み取りが空になったり、足りなかったりすることがある
        guard entries.isEmpty || !lost.isEmpty, retries < 3 else { (retries, lost) = (0, []); return remember() }
        retries += 1
        Task {   // 読み終わりを待っている人は、待たせない
            repeat { try? await Task.sleep(for: .seconds(3)) } while MenuBar.isBusy()
            await rescan()
        }
    }
    /// 開いてから最初の読み取りが済むまで待つ。何か所から呼ばれても、読むのは1回だけ（5秒ほどかかり、その間はアイコンの列が見える）。
    func ready() async {
        guard !hasRead else { return }
        let reading = first ?? Task { await rescan() }
        first = reading
        await reading.value
        first = nil
    }

    private func read(fresh: Bool) async {
        var found = await steadyItems()
        // 数が多いと、左端は並びきらずに隠れる。新しいアプリは左端に付くので、探しているものがあれば、区切りを縮めて場所を空ける
        func isShort() -> Bool { let ids = Set(found.map(\.id)); return entries.contains { !ids.contains($0.id) } }
        // 初めて読むときも、同じように左端まで見る（絵を撮るときは、そこで縮める）
        let isNew = entries.isEmpty || !missing(from: found).isEmpty
        if isNew && !canSeeIcons || isShort() && NSWorkspace.shared.runningApplications.contains(where: isUnknown) {
            divider.length = Layout.thin
            await settle()
            onButtonMoved(MenuBar.overflowFrame(expanded: true))
            _ = await expand()   // 全部並びきると、「«」はなくなる。そのときも読み直す
            found = await steadyItems(all: true)
        }
        lost = missing(from: found)
        if canSeeIcons, found.contains(where: { glyphs[$0.id] == nil }) || entries.isEmpty || !lost.isEmpty {
            found = await shootGlyphs() ?? found
        }
        guard !MenuBar.isAway else { return }   // 途中でロックされた
        let complete = !isShort() || !isWide
        // 並びきらなかったものと、固まっているアプリのものは、前に見つけたまま残す
        let kept = entries.filter { old in !found.contains { $0.id == old.id }
            && Self.isAlive(old.pid) && (!fresh || !MenuBar.responds(old.pid))
            && MenuBar.item(id: old.id, pid: old.pid) == nil }
        let all = kept + found.map(entry), order = Layout.fill(found.map(\.id), with: kept.map(\.id), as: entries.map(\.id))
        entries = order.compactMap { id in all.first { $0.id == id } }
        lost = missing(from: found)
        if complete { learnPlain() }
    }
    /// 広がった直後は、まだ一覧に出そろっていないことがあるので、変わらなくなるまで待つ。
    /// all は、区切りを縮めて全部を並べたとき。知っているものが出そろうまでは、変わらなくても、もう少し待つ。
    private func steadyItems(all: Bool = false) async -> [BarItem] {
        var found = hiddenItems(), same = 0
        let start = Date()
        var turn = 0
        func isShort() -> Bool { let ids = Set(found.map(\.id)); return entries.contains { !ids.contains($0.id) && Self.isAlive($0.pid) } }
        while turn < 15 && same < 2 || all && isShort() && Date().timeIntervalSince(start) < 0.6 {
            turn += 1
            try? await Task.sleep(for: .milliseconds(15))
            let now = hiddenItems()
            same = now.map(\.id) == found.map(\.id) && !now.isEmpty ? same + 1 : 0
            found = now
        }
        return found
    }
    /// 前にしまっていて、アプリも動いているのに、箱にも右側にも見つからないもの。
    private func missing(from found: [BarItem]) -> [String] {
        let known = Set(entries.map(\.id) + found.map(\.id) + shown().map(\.id))
        return (UserDefaults.standard.stringArray(forKey: "hidden") ?? []).filter { !known.contains($0) && Self.isRunning($0) }
    }
    private static func isRunning(_ id: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: String(id.prefix { $0 != "#" })).isEmpty
    }
    private func entry(_ item: BarItem) -> Entry {
        Entry(id: item.id, pid: item.pid, name: item.name, width: item.frame.width,
              glyph: glyphs[item.id] ?? NSRunningApplication(processIdentifier: item.pid)?.icon.map { Glyph(base: $0) })
    }

    /// 初めて見るアイコンの絵を撮る。区切りを縮めて場所を変え、2回撮る。
    /// 縮めたほうが広く使えるので、並びきらなかったものも、このとき見つかる。
    private func shootGlyphs() async -> [BarItem]? {
        var shots: [MenuBar.Shot] = []
        // 数が多いと、左端まで見るために、ここへ来る前に区切りを縮めてある。そのまま2回撮ると同じ場所になり、壁紙の模様が消えない。
        // 1枚目は、少し広げてずらした場所で撮る
        if !isWide {
            let notch = (divider.button?.window?.screen ?? NSScreen.main)?.auxiliaryTopRightArea?.minX
            let frames = hiddenItems().map(\.frame) + [MenuBar.overflowFrame(expanded: true)].compactMap { $0 }
            divider.length = Layout.thin + Layout.nudge(frames: frames, notch: notch)
            await settle()
            onButtonMoved(MenuBar.overflowFrame(expanded: true))
        }
        if let shot = await MenuBar.shoot({ self.hiddenItems() }) { shots.append(shot) }
        divider.length = Layout.thin
        await settle()
        onButtonMoved(MenuBar.overflowFrame(expanded: true))
        if let shot = await MenuBar.shoot({ self.hiddenItems() }) { shots.append(shot) }
        glyphs.merge(MenuBar.glyphs(from: shots)) { $1 }
        return (shots.map(\.items) + [hiddenItems()]).max { $0.count < $1.count }   // 撮れなくても、見つけたものは使う
    }
    /// 音量や画面共有の印など、macOS のアイコンは箱に出せない。「«」の左に入っていたら、いつも見える右側へ移す。
    private func liftSystemIcons() {
        guard let old = BarOrder.table() else { return }
        let (table, own) = withDivider(old), base = table[own] ?? 0
        let system = table.filter { $0.value > base && BarOrder.isSystem($0.key) }.map(\.key)
        let new = Layout.place(system, beside: own, left: false, in: table) ?? table
        if new != old { _ = BarOrder.write(new) }
    }
    /// 区切りの左にあるものと、ノッチの右に入りきらなかったもの。
    private func hiddenItems() -> [BarItem] { MenuBar.items().filter { Layout.isHidden(itemMidX: $0.frame.midX, edge: max(edge, leftLimit)) } }

    /// 前に撮った絵。メニューバーに出ているものでも、前に箱へ入っていれば残っている。
    func glyph(of id: String) -> Glyph? { glyphs[id] }

    /// 終わったアプリを箱から消す。
    func prune() { entries.removeAll { !Self.isAlive($0.pid) } }
    /// アプリの一覧への問い合わせは、起動や終了と重なると一瞬「いない」と返ることがあるので、プロセスそのものを見る。
    private static func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// 起動したアプリのアイコンを、探す必要があるか。
    /// アイコンを出さないアプリは覚えておき、探すのは初めて見るアプリと、アイコンを持つアプリだけにする。
    func isUnknown(_ app: NSRunningApplication) -> Bool {
        guard let bundle = app.bundleIdentifier, app.activationPolicy != .prohibited, !plain.contains(bundle) else { return false }
        return !entries.contains { $0.pid == app.processIdentifier } && MenuBar.item(id: bundle + "#0", pid: app.processIdentifier) == nil
    }
    private var plain: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "plain") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "plain") }
    }
    /// 読み直した結果、アイコンのなかったアプリを覚える。
    private func learnPlain() {
        guard lost.isEmpty, !entries.isEmpty else { return }
        let owners = Set(entries.map(\.pid) + shown().map(\.pid)), old = Date() - 9   // 起動したばかりのものは、これから出すかもしれない
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0.bundleIdentifier?.hasPrefix("com.apple.") == false && ($0.launchDate ?? .distantPast) < old }
        plain = plain.union(apps.filter { !owners.contains($0.processIdentifier) }.compactMap(\.bundleIdentifier))
            .subtracting(apps.filter { owners.contains($0.processIdentifier) }.compactMap(\.bundleIdentifier))
    }

    // MARK: 開いたアプリのアイコンを取り込む

    enum Probe { case found, none, later, blind }

    /// 開いたアプリがアイコンを出していたら、箱に入れる。last は、これで探すのをやめるとき。
    /// 畳まれたアイコンは読めず、広げて読むと、しまったアイコンの列が見えてしまう。
    /// 代わりに、そのアプリの並び順だけを「«」の右隣に書き換える。アイコンがあればそこへ出てくるので、絵を撮ってしまい直す。なければ、何も起きない。
    /// later は、今は試せないとき。blind は、並び順の表を読めないとき（フォルダの許可がない）。
    func probe(_ app: NSRunningApplication, last: Bool) async -> Probe {
        guard let bundle = app.bundleIdentifier, trusted, hasRead, !isSpread, barShown, !MenuBar.isBusy(), !isSqueezed(), MenuBar.responds(app.processIdentifier) else { return .later }
        guard isWide else { return .none }   // 何もしまっていない間は、新しいアイコンもそのまま見える
        guard BarOrder.table() != nil else { return .blind }
        guard await begin() else { return .later }
        defer { end() }
        guard let old = BarOrder.table() else { return .blind }
        let pid = app.processIdentifier, id = bundle + "#0"
        let (table, own) = withDivider(old)
        let tries = BarOrder.probes(bundle: bundle, program: app.executableURL?.lastPathComponent, leftOf: own, in: table)
        for keys in tries {
            guard let placed = Layout.place(keys, beside: own, left: false, in: table) else { continue }
            guard BarOrder.write(placed) else { return .blind }
            if let item = await arrival(id: id, pid: pid) {
                await adopt(item)
                return .found
            }
            // 出てこなかった。書いたものを消し、動かしたものは元の場所へ戻す
            let now = withDivider(BarOrder.table() ?? table).table
            _ = BarOrder.write(Layout.putBack(keys.filter { table[$0] != nil }, as: table, in: now), removing: keys.filter { table[$0] == nil })
        }
        // 前に箱へ入れていたアプリは、アイコンが遅れて出るだけかもしれないので、次に開いたときも探す
        if last, !tries.isEmpty, tries.joined().allSatisfy({ table[$0] == nil }) { plain.insert(bundle) }
        return .none
    }
    /// 「«」の右に、そのアイコンが出てくるのを待つ。出てくるときは、すぐに出る。
    private func arrival(id: String, pid: pid_t) async -> BarItem? {
        var last: BarItem?
        for _ in 0..<6 {
            try? await Task.sleep(for: .milliseconds(40))
            let item = MenuBar.item(id: id, pid: pid)
            if item != nil { chase() }   // 「«」が左へよけるので、ボタンも追いかける
            if let item, item.frame == last?.frame { return item }   // 動き終わってから撮る
            last = item
        }
        return last
    }
    /// 「«」の右に出てきたアイコンを、箱に入れる。前にしまっていたものなら、箱の中の場所も前と同じにする。
    private func adopt(_ item: BarItem) async {
        let saved = UserDefaults.standard.stringArray(forKey: "hidden") ?? []
        var entry = entry(item)
        if let glyph = await MenuBar.glyph(of: item) { entry.glyph = glyph }   // しまうと撮れないので、先に撮る
        guard await tuck(entry), saved.contains(entry.id) else { return }
        func place(_ entry: Entry) -> Int { saved.firstIndex(of: entry.id) ?? saved.count }
        entries = entries.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
        if let old = BarOrder.table() { _ = BarOrder.write(withDivider(old).table) }
        remember()
    }

    // MARK: 押す

    /// 並び順を書き換えられるなら、そのアイコンだけを「«」の隣へ出し、本物を押して、閉じたら戻す。
    /// できないとき（許可がない、空きがない）は、メニューの写しを「«」の下に出すか、広げて本物を押す。
    /// willShow は、メニューや窓を出す直前に呼ぶ。
    func press(_ entry: Entry, right: Bool = false, willShow: () -> Void) async {
        guard pressing == nil else { return }
        pressing = entry.id   // 読み直しの途中で待つときも、押したことが見えるように
        guard await begin() else { pressing = nil; return }
        defer { pressing = nil; end() }
        // 固まっているアプリは、押しても何も出ない。2秒待っても返事が戻らなければ、箱を開いたままにしてやめる
        for _ in 0..<20 where !MenuBar.responds(entry.pid) { try? await Task.sleep(for: .milliseconds(100)) }
        guard MenuBar.responds(entry.pid) else { return }
        let tight = isSqueezed()   // 右に空きがないと分かっているなら、出そうとしない
        if !tight, let table = BarOrder.table() {
            switch await pressBeside(entry, right: right, in: table, willShow: willShow) {
            case .done: return
            case .missing: entries.removeAll { $0.id == entry.id }; return remember()   // アプリの設定などで消されている
            case .failed: break
            }
        }
        var rows = right ? nil : await readMenu(entry, force: tight || spilled.contains(entry.id))
        if rows == nil, !tight, !spilled.contains(entry.id) {
            if await pressReal(entry, right: right, willShow: willShow) { return }
            spilled.insert(entry.id)
            if !right { rows = await readMenu(entry, force: true) }
        }
        willShow()
        if let rows {
            if let row = await MenuMirror.choose(rows, at: menuPoint()), await expand(), let icon = await icon(of: entry) {
                await MenuMirror.press(row, in: icon)
                try? await Task.sleep(for: .milliseconds(150))
            }
        } else {
            // 右に出しきれず、写しも作れない。左に開くのは避けられない
            divider.length = Layout.thin
            await settle()
            if await expand() {
                if let item = await arrive(entry, where: { _ in true }) { _ = await clickAndWait(item, right: right) }
                else if !unnamed.contains(entry.id), MenuBar.responds(entry.pid) { entries.removeAll { $0.id == entry.id }; remember() }   // 全部広げてもないので、アプリの設定などで消されている
            }
        }
        _ = await hide()
    }

    private enum Pressed { case done, missing, failed }
    private func pressBeside(_ entry: Entry, right: Bool, in old: [String: Double], willShow: () -> Void) async -> Pressed {
        let (table, own) = withDivider(old), full = Layout.hidingLength(edge: edge, leftLimit: leftLimit)
        let keys = BarOrder.keys(of: entry.id, pid: entry.pid, in: table), guessed = keys.filter { table[$0] == nil }
        guard isWide, !unnamed.contains(entry.id), let new = Layout.place(keys, beside: own, left: false, in: table) else { return .failed }
        guard BarOrder.write(new) else { return .failed }
        try? await Task.sleep(for: .milliseconds(60))
        divider.length = full - Layout.room(width: entry.width)
        let item = await arrive(entry) { $0.midX > (MenuBar.overflowFrame()?.maxX ?? .infinity) }
        var pressed = false
        if let item {
            willShow()
            pressed = await clickAndWait(item, right: right)
        }
        let width = MenuBar.item(id: entry.id, pid: entry.pid)?.frame.width ?? 0   // メニューで終了したときなどは、もういない
        divider.length = Layout.hidingLength(edge: edge, leftLimit: leftLimit) + width
        try? await Task.sleep(for: .milliseconds(50))   // 幅が先（reorder と同じ）
        _ = BarOrder.write(inOrder(Layout.putBack(keys, as: table, in: BarOrder.table() ?? table), own), removing: guessed)
        await takeEffect()
        _ = await hide()
        if item == nil, !guessed.isEmpty { unnamed.insert(entry.id); return .failed }   // 名前の見当が外れただけで、アイコンはある
        return pressed ? .done : item == nil && MenuBar.responds(entry.pid) ? .missing : .failed
    }
    /// 動かしたアイコンが見えて、止まるまで待つ。位置は動き出す前から行き先が返るので、少し余分に待つ。
    private func arrive(_ entry: Entry, where fits: (CGRect) -> Bool) async -> BarItem? {
        var last: CGRect?
        for _ in 0..<25 {
            try? await Task.sleep(for: .milliseconds(30))
            chase()
            guard let item = MenuBar.item(id: entry.id, pid: entry.pid), fits(item.frame) else { last = nil; continue }
            if item.frame == last {
                try? await Task.sleep(for: .milliseconds(220))
                return MenuBar.item(id: entry.id, pid: entry.pid)
            }
            last = item.frame
        }
        return nil
    }

    private func icon(of entry: Entry) async -> AXUIElement? {
        for turn in 0..<40 {
            if let icon = MenuBar.element(id: entry.id, pid: entry.pid) { return icon }
            if turn == 15, isWide {   // 左に並びきらなかった。区切りを縮めて、場所を空ける
                divider.length = Layout.thin
                await settle()
                onButtonMoved(MenuBar.overflowFrame(expanded: true))
                _ = await expand()
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return nil
    }

    private func readMenu(_ entry: Entry, force: Bool) async -> [MenuRow]? {
        var rows: [MenuRow]?
        if await expand(), let icon = await icon(of: entry) { rows = await MenuMirror.read(icon, force: force) }
        await collapse()
        if !isWide { _ = await hide() }
        return rows
    }

    private func pressReal(_ entry: Entry, right: Bool, willShow: () -> Void) async -> Bool {
        divider.length = Layout.thin
        let limit = leftLimit, item = await arrive(entry) { $0.midX > limit }
        var pressed = false
        if let item { willShow(); pressed = await clickAndWait(item, right: right) }
        _ = await hide()
        return pressed
    }

    /// 直接の命令が効かないアプリがあるので、本物のクリックを送り、出たメニューや窓が閉じるまで待つ。押せなければ false。
    private func clickAndWait(_ item: BarItem, right: Bool) async -> Bool {
        let before = Set(MenuBar.windows().map(\.number))
        // アイコンの近くに新しく出た、手前の窓。別のプログラムが出すアプリもある
        func popups() -> [MenuBar.Window] {
            MenuBar.windows().filter { $0.layer > 0 && !before.contains($0.number) && $0.pid != getpid()
                && ($0.pid == item.pid || $0.frame.minY < 80 && $0.frame.height > 40 && abs($0.frame.midX - item.frame.midX) < 400) }
        }
        var clicked = false
        for _ in 0..<6 where !clicked {
            clicked = MenuBar.click(item, right: right)
            if !clicked { try? await Task.sleep(for: .milliseconds(80)) }
        }
        guard clicked else { return false }
        var opened = popups()
        for _ in 0..<30 where opened.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
            opened = popups()
        }
        // 固定した窓など、閉じないものもある。ほかの場所を押して1秒たっても残っていたら、もう待たない
        var away: Date?
        letGo = false
        holding = true
        while !opened.isEmpty, !letGo, Date().timeIntervalSince(away ?? Date()) < 1 {
            try? await Task.sleep(for: .milliseconds(80))
            opened = popups()
            if away == nil, NSEvent.pressedMouseButtons != 0, let p = CGEvent(source: nil)?.location, !opened.contains(where: { $0.frame.contains(p) }) { away = Date() }
        }
        holding = false
        return true
    }

    // MARK: 出し入れ

    enum Spot: Equatable { case box, bar(after: String?) }   // nil は、いちばん左
    enum Moved { case done, needsAccess, noRoom, unnamed, failed }

    /// 今メニューバーに出ている、しまえるもの（左から）。
    func shown() -> [BarItem] {
        let left = MenuBar.overflowFrame()?.maxX ?? edge
        return MenuBar.items().filter { $0.frame.midX > left }
    }

    /// アイコンを箱へ、または箱からメニューバーへ動かす。メニューバーの中での並べ替えにも使う。
    func move(_ entry: Entry, to spot: Spot) async -> Moved {
        guard trusted, await begin() else { return .failed }
        defer { end() }
        if let table = BarOrder.table() { return await reorder(entry, to: spot, in: table) }
        return await (spot == .box ? slideIn(entry) : slideOut(entry)) ? .done : .needsAccess
    }

    /// 並び順の表を書き換えて動かす。
    private func reorder(_ entry: Entry, to spot: Spot, in old: [String: Double]) async -> Moved {
        let (table, own) = withDivider(old)
        var anchor = own
        if case .bar(let after?) = spot, let item = MenuBar.items().first(where: { $0.id == after }) {
            anchor = BarOrder.keys(of: after, pid: item.pid, in: table).filter { table[$0] != nil }.min { table[$0]! < table[$1]! } ?? own
        }
        // アイコンを2つ以上出しているアプリは、まとめて動く
        let app = entry.id.prefix { $0 != "#" } + "#", wasHidden = entries.contains { $0.id == entry.id }, group = shown().filter { $0.id.hasPrefix(app) }
        let length = divider.length, before = entries
        let full = Layout.hidingLength(edge: edge, leftLimit: leftLimit)
        let keys = BarOrder.keys(of: entry.id, pid: entry.pid, in: table), guessed = keys.filter { table[$0] == nil }
        guard let new = Layout.place(keys, beside: anchor, left: spot == .box, in: table) else { return .failed }
        // 区切りの幅は、アイコンの分だけ先に変えておく。並びのほうが先に変わると、空いたところへ「«」がいったん飛び出す
        if spot == .box, !wasHidden, isWide {
            divider.length = full + (group.isEmpty ? entry.width : group.reduce(0) { $0 + $1.frame.width })
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard BarOrder.write(new) else { divider.length = length; return .failed }
        if spot != .box, wasHidden, isWide {
            try? await Task.sleep(for: .milliseconds(60))
            divider.length = full - Layout.room(width: entry.width)
        }
        entries.removeAll { $0.id.hasPrefix(app) }
        if spot == .box {
            plain.remove(String(entry.id.prefix { $0 != "#" }))   // 次に開いたときも探す
            if entry.glyph?.base.isTemplate == true { glyphs[entry.id] = entry.glyph }   // アプリのロゴは仮の絵なので、覚えない
            entries += group.isEmpty ? [entry] : group.map(self.entry)
        }
        spilled.remove(entry.id)
        await takeEffect()
        _ = await hide()
        for _ in 0..<20 {
            if (MenuBar.item(id: entry.id, pid: entry.pid) == nil) == (spot == .box) { steps = []; remember(); return .done }
            try? await Task.sleep(for: .milliseconds(40))
        }
        // 出したのに見えないのは、メニューバーに空きがないとき。元の並びに戻す
        _ = BarOrder.write(Layout.putBack(keys, as: table, in: BarOrder.table() ?? table), removing: guessed)
        entries = before
        await takeEffect()
        _ = await hide()
        return spot == .box || !MenuBar.responds(entry.pid) ? .failed : guessed.isEmpty ? .noRoom : .unnamed
    }

    /// 表に、今の区切りが必ず入っているようにする。前に使った区切りは片づける。
    private func withDivider(_ old: [String: Double]) -> (table: [String: Double], own: String) {
        let name = divider.autosaveName as String, own = BarOrder.key(Bundle.main.bundleIdentifier ?? "", name)
        var table = old.filter { $0.key == own || !BarOrder.isOwn($0.key) }
        if table[own] == nil { table[own] = UserDefaults.standard.double(forKey: Self.key(name)) }
        return (inOrder(table, own), own)
    }
    /// 表の並びを、箱の並びに合わせる。
    private func inOrder(_ table: [String: Double], _ own: String) -> [String: Double] {
        let keys = entries.flatMap { entry in
            BarOrder.keys(of: entry.id, pid: entry.pid, in: table).sorted { (table[$0] ?? 0, $0) > (table[$1] ?? 0, $1) }
        }
        var seen: Set<String> = []
        return Layout.keep(keys.filter { seen.insert($0).inserted }, leftOf: own, in: table)
    }
    /// メニューバーで⌘ドラッグしたあと、しまってあるものの順番が崩れていたら直す。
    func keepOrder() async {
        guard trusted, isWide, !isSpread, !MenuBar.isBusy(), await begin() else { return }
        defer { end() }
        guard let old = BarOrder.table() else { return }
        let (table, _) = withDivider(old)
        if table != old { _ = BarOrder.write(table) }
    }
    /// 標準の「»」で広げている間に並べ替えられたら、箱の順番も合わせる。
    private func learnOrder() {
        let ids = hiddenItems().map(\.id)
        guard !MenuBar.isBusy(), entries.allSatisfy({ ids.contains($0.id) }) else { return }
        entries.sort { ids.firstIndex(of: $0.id)! < ids.firstIndex(of: $1.id)! }
    }

    /// 前にしまっていたものが「«」のすぐ右に出ていたら、しまい直す。
    /// アプリを閉じている間にアイコンを並べ替えると、区切りの場所がずれることがあるため。開いた直後に一度だけ見る。
    private func tuckBack() async {
        let saved = UserDefaults.standard.stringArray(forKey: "hidden") ?? []
        if !healed, !entries.isEmpty {
            healed = true
            var tucked = false
            for _ in 0..<8 {
                guard let item = shown().first, saved.contains(item.id) else { break }
                var entry = entry(item)
                if let glyph = await MenuBar.glyph(of: item) { entry.glyph = glyph }   // しまうと撮れないので、先に撮る
                guard await tuck(entry) else { break }
                tucked = true
            }
            if tucked {   // 箱の順番も、前と同じにする
                func place(_ entry: Entry) -> Int { saved.firstIndex(of: entry.id) ?? saved.count }
                entries.sort { place($0) < place($1) }
                if let old = BarOrder.table() { _ = BarOrder.write(withDivider(old).table) }
            }
        }
        remember()
    }

    private func tuck(_ entry: Entry) async -> Bool {
        if let table = BarOrder.table() { return await reorder(entry, to: .box, in: table) == .done }
        return await slideIn(entry)
    }

    // MARK: 区切りを移すだけの出し入れ（許可がいらない）

    /// 区切りを移した記録。名前と位置を覚えておき、出すときに逆にたどる。
    private struct Step: Codable { let id: String, name: String, position: Double }
    private var steps: [Step] {
        get { UserDefaults.standard.data(forKey: "steps").flatMap { try? JSONDecoder().decode([Step].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "steps") }
    }

    /// 「«」のすぐ右にあるアイコンなら、区切りをその右へ移すだけでしまえる。
    /// 「置きたい位置」の数字は画面の座標と一致しないので、細い区切りをもう1つ置いて、ちょうどよい数字を探す。
    private func slideIn(_ entry: Entry) async -> Bool {
        let d = UserDefaults.standard, oldName = divider.autosaveName as String, oldPosition = d.double(forKey: Self.key(oldName))
        for _ in 0..<12 where shown().first?.id != entry.id { try? await Task.sleep(for: .milliseconds(40)) }   // 離したあと、落ち着くのを待つ
        guard shown().first?.id == entry.id else { return false }
        var low = 0.0, high = oldPosition, probe: NSStatusItem?
        for turn in 0..<16 {
            let serial = d.integer(forKey: "dividerSerial") + 1, name = "divider\(serial)", position = turn == 0 ? high * 0.75 : (low + high) / 2
            d.set(serial, forKey: "dividerSerial")
            d.set(position, forKey: Self.key(name))
            let item = Self.makeItem(name, width: 1)   // 細いほど、まわりが揺れない
            let x = await place(of: item), target = shown().first { $0.id == entry.id }?.frame
            // 右どなりとの間が広いと、すぐ隣には来ない。これ以上近づけないところまで来たら、そこに決める
            if let x, let target, x > target.midX, x < target.maxX + 14 || high - low < 2 { probe = item; break }
            if let x, let target, x >= target.maxX + 14 { low = position } else { high = position }
            NSStatusBar.system.removeStatusItem(item)
            d.removeObject(forKey: Self.key(name))
        }
        guard let probe else { return false }
        let old = divider!, name = probe.autosaveName as String
        makeDivider(name, position: d.double(forKey: Self.key(name)), using: probe)
        steps.append(Step(id: entry.id, name: oldName, position: oldPosition))
        entries.append(entry)
        if entry.glyph?.base.isTemplate == true { glyphs[entry.id] = entry.glyph }   // アプリのロゴは仮の絵なので、覚えない
        _ = await hide()
        NSStatusBar.system.removeStatusItem(old)
        remember()
        return true
    }

    /// 最後にしまったものなら、区切りを前の場所へ戻すだけで出せる。
    private func slideOut(_ entry: Entry) async -> Bool {
        guard let step = steps.last, step.id == entry.id else { return false }
        steps.removeLast()
        // 先に新しい区切りを広げておくと、ほかのアイコンが飛び出さない
        let old = divider!, length = Layout.hidingLength(edge: edge - Layout.room(width: entry.width), leftLimit: leftLimit)
        makeDivider(step.name, position: step.position)
        divider.length = length
        entries.removeAll { $0.id == entry.id }
        try? await Task.sleep(for: .milliseconds(60))
        NSStatusBar.system.removeStatusItem(old)
        _ = await hide()
        remember()
        return true
    }

    /// 置いた区切りの左端。落ち着くまで待つ。
    private func place(of item: NSStatusItem) async -> CGFloat? {
        var last: CGFloat?, same = 0
        for _ in 0..<30 {
            try? await Task.sleep(for: .milliseconds(15))
            let x = item.button?.window?.frame.minX
            same = x == last && x != nil ? same + 1 : 0
            last = x
            if same >= 5 { break }
        }
        return last
    }
}
