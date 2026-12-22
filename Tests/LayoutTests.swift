import XCTest

/// 数字は実機（ノッチの右端 959）で確かめた値。
final class LayoutTests: XCTestCase {
    func testHidingLength() {
        XCTAssertEqual(Layout.hidingLength(edge: 1206, leftLimit: 959), 227)
        XCTAssertEqual(Layout.hidingLength(edge: 970, leftLimit: 959), 24)
    }
    func testExpandedWhenMovedLeftOfNotch() {
        XCTAssertTrue(Layout.isExpanded(maxX: 731, leftLimit: 959))
        XCTAssertFalse(Layout.isExpanded(maxX: 1200, leftLimit: 959))
    }
    func testIgnoredWhenTooWide() {
        XCTAssertTrue(Layout.isIgnored(maxX: 6206, edge: 1206, length: 5000))
        XCTAssertFalse(Layout.isIgnored(maxX: 1200, edge: 1206, length: 227))
        XCTAssertFalse(Layout.isIgnored(maxX: 1240, edge: 1206, length: 227))
    }
}
