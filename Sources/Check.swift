#if DEBUG
import AppKit

/// 実機での確かめ。`Caret --check` で、しまう・箱・押す・出し入れを順に試して終わる。
@MainActor
enum Check {
    static func run(_ shelf: Shelf, open: () -> Void, close: () -> Void, panel: NSPanel) async {
        func say(_ s: String) { print(s); fflush(stdout) }
        func esc() { for d in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: d)?.post(tap: .cghidEventTap) } }
        try? await Task.sleep(for: .milliseconds(600))
        say("しまった: \(shelf.entries.map(\.name))  見えている: \(MenuBar.items().map(\.name))")
        open(); try? await Task.sleep(for: .milliseconds(500))
        say("箱 \(panel.frame) 窓番号 \(panel.windowNumber)")
        try? await Task.sleep(for: .seconds(3)); close()
        for e in shelf.entries.suffix(2) {
            let t = Task { await shelf.press(e) }
            try? await Task.sleep(for: .milliseconds(1800)); esc()
            say("押す \(e.name): \(await t.value)")
        }
        if let e = shelf.entries.last {
            say("出す \(e.name): \(await shelf.takeOut(e))")
            try? await Task.sleep(for: .milliseconds(500))
            say("  見えている: \(MenuBar.items().map(\.name))")
            if let i = MenuBar.items().first(where: { $0.id == e.id }) { say("戻す: \(await shelf.putAway(i))") }
        }
        try? await Task.sleep(for: .milliseconds(600))
        say("最後 しまった: \(shelf.entries.map(\.name))  見えている: \(MenuBar.items().map(\.name))")
        NSApp.terminate(nil)
    }
}
#endif
