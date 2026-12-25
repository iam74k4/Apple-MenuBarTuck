import CoreGraphics

/// 並びと大きさの計算。画面に触らないので、テストできる。
enum Layout {
    static let thin: CGFloat = 8          // 何もしていないときの区切り
    static let ownButton: CGFloat = 30    // 区切り自身がボタンになるとき
    static let cell: CGFloat = 38
    static let gap: CGFloat = 3

    /// 区切りをこの幅にすると、それより左が macOS の「«」の中へ畳まれる。
    /// 広すぎると区切りそのものが無視されるので、ノッチ（または画面の左側）までの幅ちょうどにする。
    static func hidingLength(edge: CGFloat, leftLimit: CGFloat) -> CGFloat {
        max(thin, edge - leftLimit - 20)
    }

    /// 区切りより左にあるものが「しまう」対象。
    static func isHidden(itemMidX: CGFloat, edge: CGFloat) -> Bool { itemMidX < edge }

    /// 絵を撮るとき、1枚目のために区切りを広げる幅。広げた分だけ、左のアイコンが左へずれる。
    /// ノッチの左まで回っているアイコンは、ノッチに右詰めで並ぶので、少し広げただけでは動かない。
    /// ノッチの右の先頭（frames と「»」のうち、いちばん左）がノッチを越えるまで広げると、1つ増えた分だけ動く。
    /// notch は、ノッチの右端。ノッチのない画面では nil。
    static func nudge(frames: [CGRect], notch: CGFloat?) -> CGFloat {
        guard let notch, frames.contains(where: { $0.maxX <= notch }),
              let first = frames.filter({ $0.minX >= notch }).map(\.minX).min() else { return 20 }
        return max(20, first - notch + 12)
    }

    /// 並び順の表（数字が大きいほど左）を、moving が anchor のすぐ左（または右）に来るように書き直す。
    /// ほかのものの順番は変えない。
    static func place(_ moving: [String], beside anchor: String, left: Bool, in table: [String: Double]) -> [String: Double]? {
        guard let base = table[anchor], !moving.isEmpty, !moving.contains(anchor) else { return nil }
        var result = table.filter { !moving.contains($0.key) }
        let low = left ? base : result.values.filter { $0 < base }.max() ?? base - 64
        var high = left ? result.values.filter { $0 > base }.min() ?? base + 64 : base
        if high - low < 1 {   // 間が狭くなりすぎたら、左側を全部ずらして空ける
            for (key, value) in result where value >= high { result[key] = value + 32 }
            high += 32
        }
        let order = moving.sorted { (table[$0] ?? 0, $0) < (table[$1] ?? 0, $1) }
        for (index, key) in order.enumerated() { result[key] = low + (high - low) * Double(index + 1) / Double(order.count + 1) }
        return result
    }

    /// order（左から順）の並びを保つ。⌘ドラッグのたびに macOS は数字を付け直すが、画面に入りきらない左端のものは古い数字のまま残り、
    /// 同じ数字になったり、前後が入れ替わったりする。anchor より左にあるものだけを直し、ほかのものには触らない。
    static func keep(_ order: [String], leftOf anchor: String, in table: [String: Double]) -> [String: Double] {
        guard let base = table[anchor] else { return table }
        let keys = Array(order.filter { table[$0] ?? 0 > base }.reversed()), values = keys.map { table[$0]! }   // 右から順
        guard zip(values, values.dropFirst()).contains(where: { $0 >= $1 }) else { return table }
        var result = table, last = base
        for (key, value) in zip(keys, values.sorted()) {
            last = max(value, last + 8)
            result[key] = last
        }
        return result
    }

    /// 動かしたものを、old と同じ並びに戻す。macOS は並べ直すたびに数字を付け直すので、前の数字ではなく「どれのすぐ左だったか」で戻す。
    static func putBack(_ moved: [String], as old: [String: Double], in table: [String: Double]) -> [String: Double] {
        var result = table
        for key in moved.sorted(by: { (old[$0] ?? 0) < (old[$1] ?? 0) }) {
            guard let value = old[key] else { continue }
            let right = old.filter { $0.value < value && result[$0.key] != nil }.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key
            if let right, let placed = place([key], beside: right, left: true, in: result) { result = placed } else { result[key] = value }
        }
        return result
    }

    /// now に、いま見つからない gone を、前の並び old での場所（すぐ左にいたものの次）に差し込む。
    static func fill(_ now: [String], with gone: [String], as old: [String]) -> [String] {
        var result = now
        for id in gone where !result.contains(id) {
            let left = old.prefix { $0 != id }.last { result.contains($0) }
            result.insert(id, at: left.flatMap(result.firstIndex).map { $0 + 1 } ?? 0)
        }
        return result
    }

    /// 箱の左端。ボタンの真下に中央をそろえ、画面からはみ出さない。
    static func panelX(buttonMidX: CGFloat, width: CGFloat, screen: ClosedRange<CGFloat>) -> CGFloat {
        min(max(buttonMidX - width / 2, screen.lowerBound + 8), screen.upperBound - width - 8)
    }

    static func columns(for count: Int) -> Int { min(max(count, 1), 4) }

    /// 箱から出すアイコンのために空けておく幅。広すぎると、隣のアイコンまで出てしまう。
    static func room(width: CGFloat) -> CGFloat { max(width + 12, 48) }

    enum Move { case left, right, up, down }
    /// 矢印キーでの移動。最初の1回は、端から始める。
    static func select(_ now: Int?, _ move: Move, count: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let now else { return move == .left || move == .up ? count - 1 : 0 }
        let columns = columns(for: count)
        let step = switch move { case .left: -1; case .right: 1; case .up: -columns; case .down: columns }
        let next = now + step
        if (0..<count).contains(next) { return next }
        // 下の段が短くて真下にないときは、その段の端へ行く
        return move == .down && now / columns < (count - 1) / columns ? count - 1 : now
    }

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
