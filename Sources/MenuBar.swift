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
    /// 今メニューバーに見えているアイコン。畳まれているものは含まれない（macOS が一覧から外すため）。
    static func items() -> [BarItem] {
        NSWorkspace.shared.runningApplications.flatMap { app -> [BarItem] in
            guard app.processIdentifier != getpid(), let bundle = app.bundleIdentifier,
                  !bundle.hasPrefix("com.apple.") else { return [] }
            return items(of: app, bundle: bundle)
        }.sorted { $0.frame.minX < $1.frame.minX }
    }

    static func item(id: String, pid: pid_t) -> BarItem? {
        guard let app = NSRunningApplication(processIdentifier: pid), let bundle = app.bundleIdentifier else { return nil }
        return items(of: app, bundle: bundle).first { $0.id == id }
    }

    private static func items(of app: NSRunningApplication, bundle: String) -> [BarItem] {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        guard let bar = copy(root, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let children = copy(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { return [] }
        return children.enumerated().compactMap { index, element in
            guard let frame = frame(of: element), frame.width > 0 else { return nil }
            return BarItem(id: "\(bundle)#\(index)", pid: app.processIdentifier,
                           name: app.localizedName ?? bundle, frame: frame)
        }
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] { copy(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }

    /// アイコンそのもの。畳まれると使えなくなるので、広げている間だけ使う。
    static func element(id: String, pid: pid_t) -> AXUIElement? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.25)
        guard let index = id.split(separator: "#").last.flatMap({ Int($0) }),
              let bar = copy(root, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        let icons = children(bar as! AXUIElement)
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

    /// macOS 標準の「«」の場所（左上が原点）。畳まれたものがないときは nil。
    /// expanded は、押して横に広がったあとの「»」のほう。
    static func overflowFrame(expanded: Bool = false) -> CGRect? {
        let id = expanded ? "menu-bar-overflow-indicator-expanded" : "menu-bar-overflow-indicator"
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first else { return nil }
        let root = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        guard let bar = copy(root, "AXExtrasMenuBar"), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let children = copy(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
              let mark = children.first(where: { copy($0, kAXIdentifierAttribute) as? String == id }) else { return nil }
        return frame(of: mark)
    }

    // MARK: 押す・動かす

    /// AXPress が効かないアプリがあるので、本物のクリックを送り、ポインタは元の場所へ戻す。
    static func click(_ point: CGPoint) {
        let back = CGEvent(source: nil)?.location
        post(.leftMouseDown, point); usleep(30_000); post(.leftMouseUp, point)
        if let back { CGWarpMouseCursorPosition(back) }
    }

    /// ⌘を押しながらのドラッグ。macOS でアイコンを並べ替える、ふつうの操作と同じもの。
    static func commandDrag(from: CGPoint, to: CGPoint) {
        let back = CGEvent(source: nil)?.location
        post(.leftMouseDown, from, .maskCommand); usleep(120_000)
        for step in 1...20 {
            let t = CGFloat(step) / 20
            post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y), .maskCommand)
            usleep(16_000)
        }
        usleep(250_000); post(.leftMouseUp, to, .maskCommand)   // 並びが動き終わるのを待ってから離す
        if let back { CGWarpMouseCursorPosition(back) }
    }

    private static func post(_ type: CGEventType, _ point: CGPoint, _ flags: CGEventFlags = []) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
    }

    /// このアプリの、メニューなど手前に出ている窓の番号。
    static func popups(of pid: pid_t) -> Set<Int> {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(list.filter { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
            .compactMap { $0[kCGWindowNumber as String] as? Int })
    }

    // MARK: 絵

    /// アイコンの部分だけを撮り、背景を抜いて1色の絵にする。撮った画像はどこにも保存しない。
    static func glyph(_ item: BarItem) async -> NSImage? {
        let side: CGFloat = max(22, min(item.frame.width, 120))
        let rect = CGRect(x: item.frame.midX - side / 2, y: item.frame.midY - 11, width: side, height: 22)
        guard let shot = try? await SCScreenshotManager.captureImage(in: rect) else { return nil }
        guard let glyph = cutOut(shot, size: rect.size) else { return nil }
        return side > 34 ? firstPart(glyph) : glyph
    }

    /// 「絵＋数字」のような幅広のアイコンから、左の絵だけを取り出す（数字は変わるので、写しても古くなる）。
    private static func firstPart(_ image: NSImage) -> NSImage {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let data = cg.dataProvider?.data as Data? else { return image }
        let scale = CGFloat(cg.width) / image.size.width
        let ink = (0..<cg.width).map { x in (0..<cg.height).contains { data[$0 * cg.bytesPerRow + x * 4 + 3] > 60 } }
        guard let range = Layout.firstPart(ink: ink, minWidth: Int(10 * scale), gap: Int(2 * scale)),
              let part = cg.cropping(to: CGRect(x: range.lowerBound, y: 0, width: range.count, height: cg.height)) else { return image }
        let result = NSImage(cgImage: part, size: NSSize(width: CGFloat(range.count) / scale, height: image.size.height))
        result.isTemplate = true
        return result
    }

    static func cutOut(_ image: CGImage, size: CGSize) -> NSImage? {
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpaceCreateDeviceRGB(), info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard w > 2, let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func light(_ x: Int, _ y: Int) -> Double {
            let i = (y * w + x) * 4
            return (0.3 * Double(px[i]) + 0.59 * Double(px[i + 1]) + 0.11 * Double(px[i + 2])) / 255
        }
        var diff = [Double](repeating: 0, count: w * h), peak = 0.0
        for y in 0..<h {
            let left = light(0, y), right = light(w - 1, y)
            for x in 0..<w {
                let d = abs(light(x, y) - (left + (right - left) * Double(x) / Double(w - 1)))
                diff[y * w + x] = d; peak = max(peak, d)
            }
        }
        guard peak > 0.12 else { return nil }   // 何も写っていない
        for i in 0..<(w * h) {
            let a = max(0, min(1, (diff[i] / peak - 0.04) / 0.92))
            px[i * 4] = 0; px[i * 4 + 1] = 0; px[i * 4 + 2] = 0; px[i * 4 + 3] = UInt8(a * 255)
        }
        guard let out = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info)?.makeImage() else { return nil }
        let result = NSImage(cgImage: out, size: size)
        result.isTemplate = true
        return result
    }
}
