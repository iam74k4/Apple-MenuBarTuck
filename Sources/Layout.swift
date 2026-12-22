import CoreGraphics

/// メニューバーの並びの計算。画面に触らないので、テストできる。
enum Layout {
    static let markLength: CGFloat = 24

    /// 区切りをこの幅にすると、それより左が macOS の「«」に畳まれる。
    /// 広すぎると区切りそのものが無視されるので、ノッチまでの幅ちょうどにする。
    static func hidingLength(edge: CGFloat, leftLimit: CGFloat) -> CGFloat {
        max(markLength, edge - leftLimit - 20)
    }

    /// 「«」が押されて、区切りがノッチの左へ移ったか。
    static func isExpanded(maxX: CGFloat, leftLimit: CGFloat) -> Bool { maxX < leftLimit }

    /// 幅が広すぎて macOS に無視されたか。無視されると、右端が右へ大きく飛び出す。
    static func isIgnored(maxX: CGFloat, edge: CGFloat, length: CGFloat) -> Bool { maxX > edge + length / 2 }
}
