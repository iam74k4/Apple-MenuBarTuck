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

    func testOrderedKeepsSavedOrder() {
        XCTAssertEqual(Layout.ordered(["d", "c", "a"], like: ["a", "b", "c"]), ["a", "c", "d"])
    }
}
