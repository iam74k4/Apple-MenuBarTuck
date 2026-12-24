import AppKit
import ApplicationServices

/// ほかのアプリのメニューの写し。ノッチの左にはみ出したアイコンのメニューを、「«」の下に出すために使う。
struct MenuRow: Equatable {
    var title = "", enabled = true, mark = "", key = "", modifiers = 0, path: [Int] = [], children: [MenuRow] = []
    var isSeparator: Bool { title.isEmpty && children.isEmpty }
    /// 名前がないのに押せる項目は、絵やつまみなどの特別な中身。写しでは出せない。
    var isSpecial: Bool { isSeparator && enabled || children.contains(where: \.isSpecial) }
}

@MainActor
enum MenuMirror {
    /// メニューの中身を読む。メニューを持たないアイコン（独自の窓を出すもの）は nil。
    /// 開くまで中身が分からないものや、写しきれないものも nil にする。force なら、それでも読む。
    static func read(_ icon: AXUIElement, force: Bool) async -> [MenuRow]? {
        guard let closed = menu(of: icon), force || !MenuBar.children(closed).isEmpty else { return nil }
        var opened = false
        defer { if opened, let menu = menu(of: icon) { AXUIElementPerformAction(menu, kAXCancelAction as CFString) } }
        guard let menu = await loadedMenu(of: icon, opened: &opened) else { return nil }
        let rows = rows(of: menu, path: [])
        guard rows.contains(where: { !$0.isSeparator }), force || !rows.contains(where: \.isSpecial) else { return nil }
        return rows
    }

    /// 写しで選ばれた項目を、本物のほうで押す。
    @discardableResult
    static func press(_ row: MenuRow, in icon: AXUIElement) async -> Bool {
        var opened = false
        guard var node = await loadedMenu(of: icon, opened: &opened) else { return false }
        var target: AXUIElement?
        for (depth, index) in row.path.enumerated() {
            let items = MenuBar.children(node)
            guard items.indices.contains(index) else { target = nil; break }
            target = items[index]
            if depth < row.path.count - 1 {
                guard let sub = MenuBar.children(items[index]).first else { target = nil; break }
                node = sub
            }
        }
        // 読んだあとに中身が変わっていたら、別の項目を押さないようにやめる
        guard let target, title(target) == row.title else {
            if opened, let menu = menu(of: icon) { AXUIElementPerformAction(menu, kAXCancelAction as CFString) }
            return false
        }
        // 押した先で確認の窓が開くと、閉じるまで返事が来ない。待たずに切り上げる（時間切れが返るが、押せてはいる）
        AXUIElementSetMessagingTimeout(target, 0.3)
        let result = AXUIElementPerformAction(target, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }

    /// 開くまで中身が空のメニュー（Zoom など）は、一瞬だけ開いて読む。
    private static func loadedMenu(of icon: AXUIElement, opened: inout Bool) async -> AXUIElement? {
        guard let menu = menu(of: icon) else { return nil }
        if !MenuBar.children(menu).isEmpty { return menu }
        opened = true
        AXUIElementSetMessagingTimeout(icon, 0.1)
        AXUIElementPerformAction(icon, kAXPressAction as CFString)
        for _ in 0..<20 {
            if let menu = self.menu(of: icon), !MenuBar.children(menu).isEmpty { return menu }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return nil
    }

    private static func menu(of icon: AXUIElement) -> AXUIElement? {
        MenuBar.children(icon).first { MenuBar.copy($0, kAXRoleAttribute) as? String == kAXMenuRole }
    }
    private static func title(_ item: AXUIElement) -> String { MenuBar.copy(item, kAXTitleAttribute) as? String ?? "" }

    private static func rows(of menu: AXUIElement, path: [Int]) -> [MenuRow] {
        guard path.count < 4 else { return [] }
        return MenuBar.children(menu).enumerated().map { index, item in
            let here = path + [index]
            return MenuRow(title: title(item), enabled: MenuBar.copy(item, kAXEnabledAttribute) as? Bool ?? true,
                           mark: MenuBar.copy(item, kAXMenuItemMarkCharAttribute) as? String ?? "",
                           key: MenuBar.copy(item, kAXMenuItemCmdCharAttribute) as? String ?? "",
                           modifiers: MenuBar.copy(item, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0, path: here,
                           children: MenuBar.children(item).first.map { rows(of: $0, path: here) } ?? [])
        }
    }

    /// 写しを出して、選ばれるまで待つ。
    static func choose(_ rows: [MenuRow], at point: NSPoint) async -> MenuRow? {
        let picker = Picker()
        await popUp(picker.menu(rows), at: point)
        return picker.chosen
    }
    /// メニューを出して、閉じるまで待つ。箱が消えきるのを先に待つ。メニューが出たあとで消えると、Esc や矢印キーが前面のアプリへ行ってしまう。
    static func popUp(_ menu: NSMenu, at point: NSPoint) async {
        for _ in 0..<25 where NSApp.windows.contains(where: { $0 is BoxPanel && $0.isVisible }) { try? await Task.sleep(for: .milliseconds(20)) }
        await withCheckedContinuation { done in   // Task の中から直に出すと、閉じるまでほかの Task が止まる
            RunLoop.main.perform { MainActor.assumeIsolated { menu.popUp(positioning: nil, at: point, in: nil); done.resume() } }
        }
    }

    /// ショートカットの修飾キー。AX では「⌘なし」だけが逆向きの印になっている。
    nonisolated static func flags(_ ax: Int) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = ax & 8 == 0 ? [.command] : []
        if ax & 1 != 0 { flags.insert(.shift) }
        if ax & 2 != 0 { flags.insert(.option) }
        if ax & 4 != 0 { flags.insert(.control) }
        return flags
    }

    private final class Picker: NSObject {
        var chosen: MenuRow?
        func menu(_ rows: [MenuRow]) -> NSMenu {
            let menu = NSMenu()
            menu.autoenablesItems = false
            for row in rows {
                if row.isSeparator {
                    if let last = menu.items.last, !last.isSeparatorItem { menu.addItem(.separator()) }
                    continue
                }
                let item = NSMenuItem(title: row.title, action: #selector(pick), keyEquivalent: row.key.lowercased())
                item.keyEquivalentModifierMask = MenuMirror.flags(row.modifiers)
                item.target = self
                item.representedObject = row
                item.isEnabled = row.enabled
                item.state = row.mark.isEmpty ? .off : row.mark == "✓" ? .on : .mixed
                if !row.children.isEmpty { item.submenu = self.menu(row.children) }
                menu.addItem(item)
            }
            if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
            return menu
        }
        @objc func pick(_ item: NSMenuItem) { chosen = item.representedObject as? MenuRow }
    }
}
