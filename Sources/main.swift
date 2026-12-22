import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: Shelf!
    private var panel: NSPanel!
    private var outside: Any?
    private var cover: NSPanel!      // 「«」の上に重ねる、見えないボタン
    private var timer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        shelf = Shelf()
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: BoxView(shelf: shelf,
            press: { [weak self] e in self?.close(); Task { await self?.shelf.press(e) } },
            takeOut: { [weak self] e in self?.close(); Task { await self?.shelf.takeOut(e) } },
            grant: { [weak self] in self?.askPermissions() },
            grantIcons: { [weak self] in self?.askScreenCapture() }))
        cover = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        cover.isOpaque = false; cover.backgroundColor = .clear; cover.hasShadow = false
        cover.level = .popUpMenu
        cover.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        cover.contentView = CoverView { [weak self] right in right ? self?.showMenu() : self?.toggle() }
        shelf.onButtonMoved = { [weak self] in self?.placeCover($0) }
        timer = .scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.shelf.track() } }
        shelf.chevron.button?.target = self
        shelf.chevron.button?.action = #selector(clicked)
        shelf.chevron.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appsChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(appsChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        Task {
            try? await Task.sleep(for: .seconds(1))
            await shelf.rescan()
            #if DEBUG
            if CommandLine.arguments.contains("--check") { await Check.run(shelf, open: open, close: close, panel: panel, cover: cover) }
            #endif
        }
    }

    @objc private func appsChanged() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rescanNow), object: nil)
        perform(#selector(rescanNow), with: nil, afterDelay: 2)
    }
    @objc private func rescanNow() { if panel.isVisible { appsChanged() } else { Task { await shelf.rescan() } } }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu() } else { toggle() }
    }
    private func toggle() { if panel.isVisible { close() } else { open() } }

    private func placeCover(_ mark: CGRect?) {
        guard let mark, let top = NSScreen.screens.first?.frame.maxY else { return cover.orderOut(nil) }
        let frame = CGRect(x: mark.minX - 9, y: top - mark.maxY - 1, width: mark.width + 18, height: mark.height + 2)
        if cover.frame != frame { cover.setFrame(frame, display: true) }
        if !cover.isVisible { cover.orderFrontRegardless() }
    }

    /// 今のボタンの場所（左下が原点）
    private var buttonFrame: CGRect { cover.isVisible ? cover.frame : shelf.chevron.button?.window?.frame ?? .zero }

    private func open() {
        shelf.refreshPermissions()
        let c = buttonFrame
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(c) }), let view = panel.contentView else { return }
        let size = view.fittingSize
        let x = Layout.panelX(buttonMidX: c.midX, width: size.width, screen: (screen.frame.minX - 16)...(screen.frame.maxX + 16))
        panel.setFrame(CGRect(x: x, y: c.minY - size.height + 18, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        shelf.setOpen(true)
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() }
    }

    private func close() {
        panel.orderOut(nil); shelf.setOpen(false)
        if let outside { NSEvent.removeMonitor(outside) }; outside = nil
    }

    private func showMenu() {
        close()
        let menu = NSMenu()
        menu.addItem(withTitle: "アイコンを読み直す", action: #selector(rescanNow), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "MenuBarTuckを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.popUp(positioning: nil, at: NSPoint(x: buttonFrame.minX, y: buttonFrame.minY - 4), in: nil)
    }

    /// 一度断ると macOS は確認を出さないので、設定の画面も開く。許可は、開き直したあとに効く。
    private func askScreenCapture() {
        close()
        CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }

    private func askPermissions() {
        close()
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        CGRequestScreenCaptureAccess()
        Task { while !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(2)) }; await shelf.rescan() }
    }
}

/// 「«」の上でクリックを受け取り、macOS が横に広げる代わりに箱を出す。
final class CoverView: NSView {
    let clicked: (Bool) -> Void
    init(clicked: @escaping (Bool) -> Void) { self.clicked = clicked; super.init(frame: .zero)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel("しまったアイコンを表示") }
    required init?(coder: NSCoder) { fatalError() }
    // 完全に透明だとクリックが後ろへ抜けるので、目に見えない濃さで塗る
    override func draw(_ dirtyRect: NSRect) { NSColor.black.withAlphaComponent(0.01).setFill(); bounds.fill() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicked(false) }
    override func rightMouseDown(with event: NSEvent) { clicked(true) }
    override func accessibilityPerformPress() -> Bool { clicked(false); return true }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
