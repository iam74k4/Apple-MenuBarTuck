import XCTest

final class LayoutTests: XCTestCase {
    func testHidingLengthFitsBetweenNotchAndSeparator() {
        // 実機で確かめた値: 区切りの右端 1206、ノッチの右端 959 で 225〜227 が効いた
        XCTAssertEqual(Layout.hidingLength(edge: 1206, leftLimit: 959), 227)
        XCTAssertEqual(Layout.hidingLength(edge: 960, leftLimit: 959), 8)
    }
    func testHiddenIsLeftOfSeparator() {
        XCTAssertTrue(Layout.isHidden(itemMidX: 1200, edge: 1206))
        XCTAssertFalse(Layout.isHidden(itemMidX: 1260, edge: 1206))
    }
    /// 絵を2回撮るとき、1枚目は区切りを広げて場所をずらす。
    func testNudgeMovesIconsLeftOfNotchToo() {
        func item(_ x: CGFloat, _ width: CGFloat) -> CGRect { CGRect(x: x, y: 7, width: width, height: 24) }
        // 実機で確かめた並び: ノッチ（右端 959）の左に2つ、右は「»」が 1036.5 から。97.5 に広げると、右の先頭がノッチを越えて左の2つも動いた
        let around = [item(634, 30), item(670, 62), CGRect(x: 1036.5, y: 1, width: 18, height: 35), item(1060, 38), item(1096, 33)]
        XCTAssertEqual(Layout.thin + Layout.nudge(frames: around, notch: 959), 97.5)
        // ノッチの左に何もなければ、少しずらすだけでどれも動く
        XCTAssertEqual(Layout.nudge(frames: Array(around.dropFirst(2)), notch: 959), 20)
        XCTAssertEqual(Layout.nudge(frames: around, notch: nil), 20)   // ノッチのない画面
        XCTAssertEqual(Layout.nudge(frames: [item(634, 30), item(962, 30)], notch: 959), 20)   // 右の先頭がノッチのすぐ隣
        XCTAssertEqual(Layout.nudge(frames: [], notch: 959), 20)
    }
    func testPanelStaysOnScreen() {
        XCTAssertEqual(Layout.panelX(buttonMidX: 1233, width: 180, screen: 0...1710), 1143)
        XCTAssertEqual(Layout.panelX(buttonMidX: 1700, width: 180, screen: 0...1710), 1522)
        XCTAssertEqual(Layout.panelX(buttonMidX: 10, width: 180, screen: 0...1710), 8)
    }
    func testColumns() {
        XCTAssertEqual(Layout.columns(for: 0), 1)
        XCTAssertEqual(Layout.columns(for: 3), 3)
        XCTAssertEqual(Layout.columns(for: 9), 4)
    }

    func testFirstPartKeepsOnlyThePicture() {
        func ink(_ s: String) -> [Bool] { s.map { $0 == "#" } }
        XCTAssertEqual(Layout.firstPart(ink: ink("..######...##.##."), minWidth: 4, gap: 2), 2..<8)
        XCTAssertEqual(Layout.firstPart(ink: ink(".#..####...##"), minWidth: 4, gap: 2), 1..<8)
        XCTAssertNil(Layout.firstPart(ink: ink("....."), minWidth: 4, gap: 2))
    }

    func testArrowKeys() {
        XCTAssertEqual(Layout.select(nil, .right, count: 7), 0)
        XCTAssertEqual(Layout.select(nil, .up, count: 7), 6)
        XCTAssertEqual(Layout.select(1, .down, count: 7), 5)
        XCTAssertEqual(Layout.select(3, .down, count: 7), 6)   // 真下にないときは、下の段の端へ
        XCTAssertEqual(Layout.select(6, .down, count: 7), 6)   // いちばん下の段
        XCTAssertEqual(Layout.select(9, .down, count: 13), 12)
        XCTAssertEqual(Layout.select(0, .left, count: 7), 0)
        XCTAssertNil(Layout.select(nil, .down, count: 0))
    }

    /// 大きいほど左。順番だけを見る。
    private func order(_ table: [String: Double]?) -> [String]? { table?.sorted { $0.value > $1.value }.map(\.key) }
    func testPlaceBesideAnchor() {
        let table = ["a": 500.0, "b": 400, "|": 300, "c": 200, "d": 100, "clock": 0]
        XCTAssertEqual(order(Layout.place(["d"], beside: "|", left: true, in: table)), ["a", "b", "d", "|", "c", "clock"])
        XCTAssertEqual(order(Layout.place(["a"], beside: "|", left: false, in: table)), ["b", "|", "a", "c", "d", "clock"])
        XCTAssertEqual(order(Layout.place(["b"], beside: "c", left: false, in: table)), ["a", "|", "c", "b", "d", "clock"])
        XCTAssertEqual(order(Layout.place(["|"], beside: "a", left: true, in: table)), ["|", "a", "b", "c", "d", "clock"])
    }
    func testPlaceKeepsGroupAndMakesRoom() {
        let table = ["a": 300.2, "|": 300, "x1": 20.0, "x2": 30, "clock": 0]
        let result = Layout.place(["x1", "x2"], beside: "|", left: true, in: table)
        XCTAssertEqual(order(result), ["a", "x2", "x1", "|", "clock"])
        XCTAssertGreaterThan(result!["x1"]! - result!["|"]!, 1)
        XCTAssertNil(Layout.place(["x1"], beside: "なし", left: true, in: table))
        XCTAssertNil(Layout.place([], beside: "|", left: true, in: table))
    }
    func testPlaceManyTimesStaysInOrder() {
        var table = ["|": 300.0, "clock": 0], expected: [String] = []
        for n in 0..<60 { table["i\(n)"] = Double(n) + 0.5; table = Layout.place(["i\(n)"], beside: "|", left: true, in: table)!; expected.append("i\(n)") }
        XCTAssertEqual(order(table), expected + ["|", "clock"])
    }

    func testRoomFitsWideIcons() {
        XCTAssertEqual(Layout.room(width: 22), 48)
        XCTAssertEqual(Layout.room(width: 36), 48)
        XCTAssertEqual(Layout.room(width: 62), 74)   // 絵の右に数字が付くもの
    }

    /// macOS が付け直した数字が同じになったり、左端だけ古いまま残ったりしても、箱の順番を保つ。
    func testKeep() {
        let tied = ["a": 892.0, "b": 868, "c": 868, "d": 690, "own": 311, "x": 700, "e": 229]
        let kept = Layout.keep(["a", "b", "c", "d"], leftOf: "own", in: tied)
        XCTAssertEqual(order(kept.filter { $0.key != "x" }), ["a", "b", "c", "d", "own", "e"])
        XCTAssertEqual(kept["x"], 700)
        let stale = ["a": 634.0, "b": 613, "c": 750, "d": 690, "own": 311, "e": 229]   // a と b だけ古い数字
        XCTAssertEqual(order(Layout.keep(["a", "b", "c", "d"], leftOf: "own", in: stale)), ["a", "b", "c", "d", "own", "e"])
        let fine = ["a": 500.0, "b": 400, "own": 300, "e": 200]
        XCTAssertEqual(Layout.keep(["a", "b", "e"], leftOf: "own", in: fine), fine)   // 合っていれば触らない
        XCTAssertEqual(Layout.keep(["b", "a"], leftOf: "なし", in: fine), fine)
    }

    /// 途中で数字が付け直されても、元の隣へ戻る。
    func testPutBack() {
        let old = ["a": 400.0, "b": 300, "c": 200, "own": 100, "d": 50]
        func order(_ table: [String: Double]) -> [String] { table.sorted { $0.value > $1.value }.map(\.key) }
        let renumbered = ["a": 900.0, "c": 700, "own": 500, "b": 450, "d": 100]   // b を出している間に付け直された
        XCTAssertEqual(order(Layout.putBack(["b"], as: old, in: renumbered)), ["a", "b", "c", "own", "d"])
        XCTAssertEqual(order(Layout.putBack(["a", "c"], as: old, in: ["b": 800, "own": 500, "a": 480, "c": 470, "d": 10])), ["a", "b", "c", "own", "d"])
    }

    /// 起動直後で一部しか見つからなくても、控えの並びは変わらない。
    func testFillKeepsOldOrder() {
        let old = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(Layout.fill(["d", "e"], with: ["a", "b", "c"], as: old), old)
        XCTAssertEqual(Layout.fill(["a", "e", "新"], with: ["b", "d"], as: old), ["a", "b", "d", "e", "新"])
        XCTAssertEqual(Layout.fill([], with: ["b"], as: old), ["b"])
        XCTAssertEqual(Layout.fill(["a"], with: ["a"], as: old), ["a"])
    }
}
