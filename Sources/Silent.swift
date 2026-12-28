import Foundation

/// 返事をしないアプリ（固まっているものなど）の覚え。聞くたびに画面の動きが止まるので、返事が戻るまでは聞かない。
final class Silent: @unchecked Sendable {
    private let pause: TimeInterval, answers: (pid_t) -> Bool
    private let lock = NSLock()
    private var pids: Set<pid_t> = []

    /// answers は、裏で true になるまで繰り返し呼ぶ。
    init(pause: TimeInterval = 0.2, answers: @escaping (pid_t) -> Bool) { (self.pause, self.answers) = (pause, answers) }

    func contains(_ pid: pid_t) -> Bool { lock.withLock { pids.contains(pid) } }
    func add(_ pid: pid_t) { if lock.withLock({ pids.insert(pid).inserted }) { check(pid) } }

    private func check(_ pid: pid_t, after delay: TimeInterval = 0) {
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            if answers(pid) { lock.withLock { _ = pids.remove(pid) } } else { check(pid, after: pause) }
        }
    }
}
