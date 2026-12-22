import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var shelf: Shelf!
    private var panel: NSPanel!
    private var outside: Any?

    func applicationDidFinishLaunching(_ note: Notification) {
        shelf = Shelf()
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: BoxView(shelf: shelf,
            press: { [weak self] e in self?.close(); Task { await self?.shelf.press(e) } },
            takeOut: { [weak self] e in self?.close(); Task { await self?.shelf.takeOut(e) } },
            grant: { [weak self] in self?.askPermissions() }))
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
            if CommandLine.arguments.contains("--check") { await Check.run(shelf, open: open, close: close, panel: panel) }
            #endif
        }
    }

    @objc private func appsChanged() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(rescanNow), object: nil)
        perform(#selector(rescanNow), with: nil, afterDelay: 2)
    }
    @objc private func rescanNow() { if panel.isVisible { appsChanged() } else { Task { await shelf.rescan() } } }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp { showMenu() } else if panel.isVisible { close() } else { open() }
    }

    private func open() {
        shelf.refreshPermissions()
        guard let screen = shelf.chevron.button?.window?.screen, let view = panel.contentView else { return }
        let size = view.fittingSize, c = shelf.chevronFrame
        let x = Layout.panelX(chevronMidX: c.midX, width: size.width, screen: (screen.frame.minX - 16)...(screen.frame.maxX + 16))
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
        menu.addItem(withTitle: "Caretを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        if let button = shelf.chevron.button { menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button) }
    }

    private func askPermissions() {
        close()
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        CGRequestScreenCaptureAccess()
        Task { while !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(2)) }; await shelf.rescan() }
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
