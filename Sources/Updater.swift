import AppKit
import Sparkle

/// Sparkle によるアップデート。配信先（Info.plist の SUFeedURL）が空なら、何もしない。
/// メニューバーだけのアプリは前面に出ないので、定期の確認で見つけたアップデートを Sparkle の窓で出すと、ほかのアプリの後ろに隠れる。
/// 代わりに、箱の下の1行と右クリックのメニューで知らせて、選ばれたら Sparkle の窓を出す。
@MainActor
final class Updater: NSObject {
    /// 見つけたアップデートを、まだ見せていない。
    private(set) var waiting = false { didSet { if waiting != oldValue { onChange() } } }
    var onChange: () -> Void = {}
    /// Sparkle の窓を閉じたあと。
    var onClose: () -> Void = {}
    private var controller: SPUStandardUpdaterController?

    override init() {
        super.init()
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String, !feed.isEmpty else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
    }

    var isOn: Bool { controller != nil }

    /// 「アップデートを確認…」「アップデートがあります…」。見つけてあれば、Sparkle がその窓を出す。
    func check() {
        NSApp.comeFront()   // Sparkle の窓が、ほかのアプリの後ろに出ないように
        controller?.checkForUpdates(nil)
    }
}

extension Updater: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// 定期の確認では、窓を勝手に出さない。起動の直後でも同じ（ログインのたびに開くアプリなので、ログインの直後に窓が出ることになる）。
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        MainActor.assumeIsolated { if handleShowingUpdate { NSApp.comeFront() } else { waiting = true } }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { waiting = false }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { waiting = false; onClose() }
    }
}
