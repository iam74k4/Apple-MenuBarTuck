import XCTest

/// 開いたアプリのアイコンを、広げずに探すときに動かす名前。
@MainActor
final class OrderTests: XCTestCase {
    private let own = "status:com.iam74k4.MenuBarTuck::divider1"
    // 数字が大きいほど左。区切り（100）より大きいものが、箱の中
    private var table: [String: Double] {
        [own: 100, "module:WiFi": 50, "status:us.zoom.xos::Item-0": 300, "status:AppMixer::Item-0": 200, "status:com.shown.app::Item-0": 80,
         "status:com.two.app::Item-0": 400, "status:com.two.app::Item-1": 60]
    }

    /// 表にまだないアプリは、決まった名前で、識別子・実行ファイルの名前の順に1つずつ試す。
    func testNewAppIsTriedByBothNames() {
        XCTAssertEqual(BarOrder.probes(bundle: "com.new.app", program: "NewApp", leftOf: own, in: table),
                       [["status:com.new.app::Item-0"], ["status:NewApp::Item-0"]])
        XCTAssertEqual(BarOrder.probes(bundle: "com.new.app", program: nil, leftOf: own, in: table), [["status:com.new.app::Item-0"]])
        XCTAssertEqual(BarOrder.probes(bundle: "Same", program: "Same", leftOf: own, in: table), [["status:Same::Item-0"]])
    }

    /// 前に箱へ入れたアプリは、表にある名前だけを動かす。
    func testTuckedAppUsesItsOwnName() {
        XCTAssertEqual(BarOrder.probes(bundle: "us.zoom.xos", program: "zoom.us", leftOf: own, in: table), [["status:us.zoom.xos::Item-0"]])
        // 実行ファイルの名前で入っているアプリ
        XCTAssertEqual(BarOrder.probes(bundle: "com.iam74k4.AppMixer", program: "AppMixer", leftOf: own, in: table), [["status:AppMixer::Item-0"]])
        // アイコンが2つあるアプリは、箱の中のものだけ
        XCTAssertEqual(BarOrder.probes(bundle: "com.two.app", program: "Two", leftOf: own, in: table), [["status:com.two.app::Item-0"]])
    }

    /// 見える側に置いてあるアプリは、自分で出てくるので、動かさない。
    func testShownAppIsLeftAlone() {
        XCTAssertEqual(BarOrder.probes(bundle: "com.shown.app", program: "Shown", leftOf: own, in: table), [])
    }

    /// 似た名前のアプリの分は、動かさない。
    func testOtherAppsWithSimilarNamesAreNotMoved() {
        var table = table
        table["status:us.zoom.xos.helper::Item-0"] = 350
        XCTAssertEqual(BarOrder.probes(bundle: "us.zoom.xos", program: nil, leftOf: own, in: table), [["status:us.zoom.xos::Item-0"]])
    }

    /// 区切りが表にないときは、何もしない。
    func testNothingWithoutDivider() {
        XCTAssertEqual(BarOrder.probes(bundle: "com.new.app", program: "NewApp", leftOf: "status:gone::divider", in: table), [])
    }

    /// 探すときは「«」のすぐ右に置き、出てこなければ元の場所へ戻す。ほかのものは動かさない。
    func testProbeAndPutBack() {
        let key = "status:us.zoom.xos::Item-0"
        let placed = Layout.place([key], beside: own, left: false, in: table)!
        XCTAssertLessThan(placed[key]!, placed[own]!)
        XCTAssertGreaterThan(placed[key]!, placed["status:com.shown.app::Item-0"]!)   // 見える側の、いちばん左
        let back = Layout.putBack([key], as: table, in: placed)
        XCTAssertGreaterThan(back[key]!, back["status:AppMixer::Item-0"]!)
        XCTAssertLessThan(back[key]!, back["status:com.two.app::Item-0"]!)
        for other in table.keys where other != key { XCTAssertEqual(back[other], table[other], other) }
    }
}
