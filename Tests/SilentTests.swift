import XCTest

/// 返事をしないアプリに、何度も聞かないこと。
final class SilentTests: XCTestCase {
    /// 返事が戻るまでは覚えていて、戻ったら忘れる。
    func testRemembersUntilItAnswers() {
        let lock = NSLock(), forgotten = expectation(description: "返事が戻ったら忘れる")
        var asked = 0, back = false
        let silent = Silent(pause: 0.01) { pid in lock.withLock { XCTAssertEqual(pid, 7); asked += 1; return back } }
        XCTAssertFalse(silent.contains(7))
        silent.add(7)
        while lock.withLock({ asked < 3 }) { usleep(1_000) }
        XCTAssertTrue(silent.contains(7))
        XCTAssertFalse(silent.contains(8))
        lock.withLock { back = true }
        DispatchQueue.global().async { while silent.contains(7) { usleep(1_000) }; forgotten.fulfill() }
        wait(for: [forgotten], timeout: 5)
    }

    /// 何度足しても、確かめに行くのは1か所から。
    func testAddingTwiceChecksOnce() {
        let lock = NSLock()
        var asked = 0
        let silent = Silent(pause: 60) { _ in lock.withLock { asked += 1; return false } }
        for _ in 0..<5 { silent.add(7) }
        usleep(200_000)
        XCTAssertEqual(lock.withLock { asked }, 1)
    }
}
