import CoreGraphics

/// メニューバーの並びの計算。画面に触らないので、テストできる。
enum Layout {
    /// 区切りをこの幅にすると、矢印より左が macOS の「«」の中へ畳まれる。
    /// 広すぎると区切りそのものが無視されるので、ノッチ（または画面の左側）までの幅ちょうどにする。
    static func hidingLength(chevronMinX: CGFloat, leftLimit: CGFloat) -> CGFloat {
        max(8, chevronMinX - leftLimit - 28)
    }

    /// 矢印より左にあるものが「しまう」対象。
    static func isHidden(itemMidX: CGFloat, chevronMinX: CGFloat) -> Bool { itemMidX < chevronMinX }

    /// 箱の左端。矢印の真下に中央をそろえ、画面からはみ出さない。
    static func panelX(chevronMidX: CGFloat, width: CGFloat, screen: ClosedRange<CGFloat>) -> CGFloat {
        min(max(chevronMidX - width / 2, screen.lowerBound + 8), screen.upperBound - width - 8)
    }

    static func columns(for count: Int) -> Int { min(max(count, 1), 4) }
}
