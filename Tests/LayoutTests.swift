import XCTest

final class LayoutTests: XCTestCase {
    func testHidingLengthFitsBetweenNotchAndChevron() {
        // 実機で確かめた値: 矢印の左端 1214、ノッチの右端 959 で 225〜227 が効いた
        XCTAssertEqual(Layout.hidingLength(chevronMinX: 1214, leftLimit: 959), 227)
        XCTAssertEqual(Layout.hidingLength(chevronMinX: 960, leftLimit: 959), 8)
    }
    func testHiddenIsLeftOfChevron() {
        XCTAssertTrue(Layout.isHidden(itemMidX: 1200, chevronMinX: 1214))
        XCTAssertFalse(Layout.isHidden(itemMidX: 1260, chevronMinX: 1214))
    }
    func testPanelStaysOnScreen() {
        XCTAssertEqual(Layout.panelX(chevronMidX: 1233, width: 180, screen: 0...1710), 1143)
        XCTAssertEqual(Layout.panelX(chevronMidX: 1700, width: 180, screen: 0...1710), 1522)
        XCTAssertEqual(Layout.panelX(chevronMidX: 10, width: 180, screen: 0...1710), 8)
    }
    func testColumns() {
        XCTAssertEqual(Layout.columns(for: 0), 1)
        XCTAssertEqual(Layout.columns(for: 3), 3)
        XCTAssertEqual(Layout.columns(for: 9), 4)
    }
}
