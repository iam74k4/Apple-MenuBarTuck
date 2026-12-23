import AppKit
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var fold: Fold!

    func applicationDidFinishLaunching(_ note: Notification) {
        fold = Fold()
        fold.menu = { [weak self] in self?.makeMenu() ?? NSMenu() }
        // 初めて開いたときに「ログイン時に開く」をオンにする。あとで切ったら、そのままにする
        if !UserDefaults.standard.bool(forKey: "loginItemSet"), (try? SMAppService.mainApp.register()) != nil {
            UserDefaults.standard.set(true, forKey: "loginItemSet")
        }
        // 位置が決まるのを待ってからしまう
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { MainActor.assumeIsolated { self.fold.close() } }
    }

    /// もう一度開いたら広げる（境目の線を押すと設定が出る）
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { fold.open(); return false }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "⌘を押しながらドラッグして、この線の左に置くとしまいます", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "ログイン時に開く", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(withTitle: "MenuBarTuckを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch { NSApp.activate(); NSAlert(error: error).runModal() }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
