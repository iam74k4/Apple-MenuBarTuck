import CoreGraphics

/// メニューバーの並びの計算。画面に触らないので、テストできる。
enum Layout {
    /// 区切りをこの幅にすると、それより左が macOS の「«」の中へ畳まれる。
    /// 広すぎると区切りそのものが無視されるので、ノッチ（または画面の左側）までの幅ちょうどにする。
    static func hidingLength(edge: CGFloat, leftLimit: CGFloat) -> CGFloat {
        max(8, edge - leftLimit - 20)
    }

    /// 区切りより左にあるものが「しまう」対象。
    static func isHidden(itemMidX: CGFloat, edge: CGFloat) -> Bool { itemMidX < edge }

    /// 箱の左端。ボタンの真下に中央をそろえ、画面からはみ出さない。
    static func panelX(buttonMidX: CGFloat, width: CGFloat, screen: ClosedRange<CGFloat>) -> CGFloat {
        min(max(buttonMidX - width / 2, screen.lowerBound + 8), screen.upperBound - width - 8)
    }

    /// 覚えている順に並べる。初めてのものは後ろに足す。
    static func ordered(_ ids: [String], like saved: [String]) -> [String] {
        saved.filter(ids.contains) + ids.filter { !saved.contains($0) }
    }

    static func columns(for count: Int) -> Int { min(max(count, 1), 4) }

    /// 列ごとの「何か描いてあるか」から、最初のひとかたまりを探す。minWidth より細いものは、次とまとめる。
    static func firstPart(ink: [Bool], minWidth: Int, gap: Int) -> Range<Int>? {
        guard let start = ink.firstIndex(of: true) else { return nil }
        var last = start
        for x in start..<ink.count {
            if ink[x] { last = x } else if x - last >= gap, last - start + 1 >= minWidth { break }
        }
        return start..<(last + 1)
    }
}
