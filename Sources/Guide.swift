import AppKit
import ServiceManagement
import SwiftUI

extension NSApplication {
    private static var before: NSRunningApplication?

    /// 確認や案内の窓を出すときに、前面に出る。メニューバーだけのアプリは、開いても macOS が前面にしない。
    /// activate() だけでは、ほかのアプリが前面のままで、窓が灰色になり、Return も効かない。
    func comeFront() {
        if !isActive { Self.before = NSWorkspace.shared.frontmostApplication }
        activate(ignoringOtherApps: true)
    }
    /// 窓を閉じたら、前面を元のアプリへ返す。返さないと、窓のないこのアプリが前面のまま残り、キーがどこにも届かない。
    func goBack() {
        if isActive, let before = Self.before, !before.isTerminated, before != .current { before.activate() }
        Self.before = nil
    }
}

/// 初めて開いたときの案内の中身。許可を1つずつ頼み、「ログイン時に開く」は先に聞く。
@MainActor @Observable
final class Guide {
    enum Grant { case ask, waiting, returned, done }   // returned は、許可を頼んだあと、まだのまま戻ってきたとき

    /// macOS に聞くこと・頼むこと（テストでは差し替える）
    struct System {
        var hasAccess, hasIcons, hasOrder, opensAtLogin: () -> Bool
        var askAccess, askIcons, askOrder: () -> Void
        var setLogin: (Bool) -> Void
    }

    private(set) var access = Grant.ask   // アクセシビリティ。これがないと始められない
    private(set) var icons = Grant.ask    // 画面収録。なくても始められる
    private(set) var order = Grant.ask    // 並び順のフォルダ。なくても始められる
    private(set) var login = false
    @ObservationIgnored private let system: System
    @ObservationIgnored private var asked = Date.distantPast

    init(_ system: System) { self.system = system; look(); lookOrder() }

    /// 今の許可を見る。新しく許可されたら true
    @discardableResult
    func look() -> Bool {
        let before = (access, icons)
        if system.hasAccess() { access = .done } else if access == .done { access = .ask }
        if system.hasIcons() { icons = .done } else if icons == .done { icons = .ask }
        login = system.opensAtLogin()
        return before.0 != .done && access == .done || before.1 != .done && icons == .done
    }
    /// 頼んだのに、こちらが前面のままなら、確認が出なかったか、断られている。待つのをやめて、もう一度頼めるようにする。
    func watch(active: Bool, now: Date = Date()) -> Bool {
        let granted = look()
        if active, now.timeIntervalSince(asked) > 4 { back() }
        return granted
    }
    /// システム設定などから戻ってきたら、まだのものは、もう一度頼めるようにする。
    func back() {
        look()
        if access == .waiting { access = .returned }
        if icons == .waiting { icons = .returned }
    }
    func askAccess() {
        if icons == .waiting { icons = .returned }
        (access, asked) = (.waiting, Date())
        system.askAccess()
    }
    func askIcons() {
        if access == .waiting { access = .returned }
        (icons, asked) = (.waiting, Date())
        system.askIcons()
    }
    /// フォルダは、その場で選んでもらう。待つことがないので、済んだかどうかだけを見る。
    func askOrder() {
        back()
        system.askOrder()
        lookOrder()
    }
    private func lookOrder() { order = system.hasOrder() ? .done : .ask }
    func setLogin(_ on: Bool) { system.setLogin(on); look() }
}

extension Guide.System {
    static let mac = Self(
        hasAccess: { AXIsProcessTrusted() },
        hasIcons: { CGPreflightScreenCaptureAccess() },
        hasOrder: { MainActor.assumeIsolated { BarOrder.table() != nil } },
        opensAtLogin: { SMAppService.mainApp.status == .enabled },
        askAccess: {
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            openSettings("Privacy_Accessibility")
        },
        askIcons: {
            CGRequestScreenCaptureAccess()
            openSettings("Privacy_ScreenCapture")
        },
        askOrder: {
            MainActor.assumeIsolated {
                guard BarOrder.askAccess() == false else { return }
                let alert = NSAlert()
                alert.messageText = "並び順を読めませんでした"
                alert.informativeText = "フォルダは許可されましたが、中の並び順を読めません。macOS の作りが変わった可能性があります。"
                alert.runModal()
            }
        },
        setLogin: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { if SMAppService.mainApp.status != .requiresApproval { NSApp.comeFront(); NSAlert(error: error).runModal() } }   // 前面を返すのは、呼んだ側
            // システム設定で切られていると、そこでしかオンに戻せない
            if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        })

    /// 初めてなら、macOS の確認に「システム設定を開く」が付いている。2回目からは確認が出ないことがあるので、直に開く。
    private static func openSettings(_ pane: String) {
        let key = "asked \(pane)"
        defer { UserDefaults.standard.set(true, forKey: key) }
        guard UserDefaults.standard.bool(forKey: key),
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

struct GuideView: View {
    let guide: Guide
    let start: () -> Void
    let reopen: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 80, height: 80).accessibilityHidden(true)
                Text("MenuBarTuck をはじめる").font(.title2.bold())
                Text("メニューバーのアイコンを、小さな箱にしまえます。").foregroundStyle(.secondary)
            }.padding(.bottom, 6)
            group {
                row("accessibility", "アクセシビリティ", guide.access == .waiting ? "システム設定でオンにしてください" : "しまう・押すために使います") {
                    grant(guide.access, name: "アクセシビリティ", next: true, ask: guide.askAccess)
                }
                Divider().padding(.horizontal, 14)
                row("menubar.dock.rectangle.badge.record", "画面収録", iconsNote) {
                    // macOS は、画面収録の許可を、開き直すまで知らせてこない
                    if guide.icons == .returned { Button("開き直す", action: reopen) }
                    else { grant(guide.icons, name: "画面収録", next: guide.access == .done, ask: guide.askIcons) }
                }
                Divider().padding(.horizontal, 14)
                row("folder", "並び順のフォルダ", "箱から押す・出すのに使います。\nなくても始められます") {
                    grant(guide.order, name: "並び順のフォルダ", next: guide.access == .done && guide.icons == .done, ask: guide.askOrder)
                }
            }
            group {
                row("power", "ログイン時に開く", "メニューバーに、いつも出しておく") {
                    Toggle("ログイン時に開く", isOn: Binding { guide.login } set: { guide.setLogin($0) }).toggleStyle(.switch).labelsHidden()
                }
            }
            // 青くするのは、次に押すものだけ
            let begin = Button(action: start) { Text("はじめる").frame(maxWidth: .infinity) }.controlSize(.extraLarge)
            if guide.access == .done, guide.icons == .done, guide.order == .done { begin.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) }
            else { begin.disabled(guide.access != .done) }
        }
        .padding(24)
        .frame(width: 420)
        .fixedSize()
    }

    private var iconsNote: String {
        switch guide.icons {
        case .waiting: "システム設定でオンにしてください。\n開き直しても、続きから始まります"
        case .returned: "システム設定でオンにしたら、\n開き直すと使えます"
        default: "同じ絵で並べるために使います。\n画面は保存も送信もしません"
        }
    }

    private func group(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 0, content: rows).background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 14))
    }
    private func row(_ symbol: String, _ title: String, _ note: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title3).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control()
        }.padding(.horizontal, 14).padding(.vertical, 12)
    }
    @ViewBuilder private func grant(_ state: Guide.Grant, name: String, next: Bool, ask: @escaping () -> Void) -> some View {
        switch state {
        case .done: Label("許可済み", systemImage: "checkmark").foregroundStyle(.green).fontWeight(.medium)
        case .waiting: Text("待っています").foregroundStyle(.orange).fontWeight(.medium)
        case .ask, .returned:
            let button = Button("許可…", action: ask).accessibilityLabel("\(name)を許可")
            if next { button.buttonStyle(.borderedProminent) } else { button }
        }
    }
}

/// 案内のウインドウ。開いている間だけ、許可されたかを見張る。
@MainActor
final class GuideWindow: NSObject, NSWindowDelegate {
    private let guide: Guide, window: NSWindow
    private let closed: () -> Void
    private var timer: Timer?

    init(_ system: Guide.System = .mac, start: @escaping () -> Void, closed: @escaping () -> Void) {
        let guide = Guide(system)
        self.guide = guide
        self.closed = closed
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        super.init()
        window.title = "MenuBarTuck をはじめる"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: GuideView(guide: guide, start: start, reopen: Self.reopen))
        view.safeAreaRegions = []   // タイトルバーの分の余白を付けない
        window.contentView = view
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(back), name: NSApplication.didBecomeActiveNotification, object: nil)
        timer = .scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.guide.watch(active: NSApp.isActive) == true { self?.show() } }   // オンになったら、続きを前に出す
        }
    }

    func show() {
        if !window.isVisible { window.setContentSize(window.contentView?.fittingSize ?? .zero); window.center() }
        window.orderFrontRegardless()
        window.makeKey()
        NSApp.comeFront()
    }
    func close() { window.close() }
    @objc private func back() { guide.back() }

    func windowWillClose(_ note: Notification) {
        timer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        closed()
        NSApp.goBack()
    }

    /// 自分が終わるのを待ってから、もう一度開く。
    private static func reopen() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "while kill -0 $0 2>/dev/null; do sleep 0.1; done; open \"$1\"", "\(ProcessInfo.processInfo.processIdentifier)", Bundle.main.bundlePath]
        if (try? shell.run()) != nil { NSApp.terminate(nil) }
    }
}
