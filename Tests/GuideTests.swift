import XCTest

@MainActor
final class GuideTests: XCTestCase {
    private var hasAccess = false, hasIcons = false, hasOrder = false, login = false, asked: [String] = []
    private var allows = true   // フォルダを選ぶ窓で「許可」を押すか
    private func make() -> Guide {
        Guide(.init(hasAccess: { self.hasAccess }, hasIcons: { self.hasIcons }, hasOrder: { self.hasOrder }, opensAtLogin: { self.login },
                    askAccess: { self.asked.append("access") }, askIcons: { self.asked.append("icons") },
                    askOrder: { self.asked.append("order"); self.hasOrder = self.allows }, setLogin: { self.login = $0 }))
    }

    /// 開いただけでは、何も頼まず、何もオンにしない。
    func testOpeningAsksNothing() {
        let guide = make()
        XCTAssertEqual([guide.access, guide.icons], [.ask, .ask])
        XCTAssertFalse(guide.login)
        XCTAssertEqual(asked, [])
    }

    func testGrantsOneByOne() {
        let guide = make()
        guide.askAccess()
        XCTAssertEqual([guide.access, guide.icons], [.waiting, .ask])
        XCTAssertFalse(guide.look())
        hasAccess = true
        XCTAssertTrue(guide.look(), "オンになったら、案内を前に出す")
        XCTAssertFalse(guide.look(), "前に出すのは1回だけ")
        guide.askIcons()
        hasIcons = true
        XCTAssertTrue(guide.look())
        XCTAssertEqual([guide.access, guide.icons], [.done, .done])
        XCTAssertEqual(asked, ["access", "icons"])
    }

    /// 許可せずに戻ってきても、行き止まりにならない。
    func testComingBackWithoutGranting() {
        let guide = make()
        guide.askAccess()
        guide.back()
        XCTAssertEqual(guide.access, .returned)
        guide.askAccess()
        guide.askIcons()
        XCTAssertEqual([guide.access, guide.icons], [.returned, .waiting], "待つのは1つだけ")
        XCTAssertEqual(asked, ["access", "access", "icons"])
    }

    /// 確認が出なかったときも、「待っています」のまま止まらない。
    func testStopsWaitingWhenNothingAppeared() {
        let guide = make()
        guide.askIcons()
        XCTAssertFalse(guide.watch(active: true))
        XCTAssertEqual(guide.icons, .waiting, "確認が出るまでの間は、待つ")
        XCTAssertFalse(guide.watch(active: false, now: Date() + 60))
        XCTAssertEqual(guide.icons, .waiting, "システム設定が前にある間は、待つ")
        XCTAssertFalse(guide.watch(active: true, now: Date() + 5))
        XCTAssertEqual(guide.icons, .returned)
        hasIcons = true
        XCTAssertTrue(guide.watch(active: false), "あとからオンになっても、案内を前に出す")
    }

    /// 画面収録を許可すると macOS が開き直すので、済んだところから続ける。
    func testResumesAfterReopening() {
        (hasAccess, hasIcons) = (true, true)
        let guide = make()
        XCTAssertEqual([guide.access, guide.icons], [.done, .done])
    }

    /// フォルダは、その場で選ぶ。やめても、もう一度頼める。ほかの許可を待っている途中なら、待つのをやめる。
    func testOrderFolderIsOptional() {
        let guide = make()
        XCTAssertEqual(guide.order, .ask)
        allows = false
        guide.askIcons()
        guide.askOrder()
        XCTAssertEqual([guide.icons, guide.order], [.returned, .ask])
        allows = true
        guide.askOrder()
        XCTAssertEqual(guide.order, .done)
        XCTAssertEqual(asked, ["icons", "order", "order"])
        hasOrder = true
        XCTAssertEqual(make().order, .done, "開き直しても、済んだまま")
    }

    func testLoginIsChosenByHand() {
        let guide = make()
        guide.setLogin(true)
        XCTAssertTrue(guide.login && login)
        guide.setLogin(false)
        XCTAssertFalse(guide.login || login)
    }
}
