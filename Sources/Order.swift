import AppKit

/// メニューバーの並び順。
/// macOS 27 は、アイコンごとの数字（大きいほど左）を1つの表で持っていて、書き換えるとその場で並び替わる。
/// 入りきらないアイコンがある間は⌘ドラッグが効かないので、代わりにこの表を使う。
/// 表は保護された場所にあり、最初に一度だけ、利用者がフォルダを選んで許可する。
@MainActor
enum BarOrder {
    private static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Group Containers/com.apple.MenuBar", directoryHint: .isDirectory)
    private static let domain = "com.apple.MenuBar" as CFString, name = "TrailingItemPreferredPositions" as CFString
    private static let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
    private static var opened: URL?

    // 別のアプリの入れ物にある設定を読み書きする関数は公開されていないので、名前で探す。なければ、動かせないだけで済む
    private typealias Copy = @convention(c) (CFString, CFString, CFString, CFString, CFString) -> Unmanaged<CFTypeRef>?
    private typealias Store = @convention(c) (CFString, CFTypeRef?, CFString, CFString, CFString, CFString) -> Void
    private typealias Sync = @convention(c) (CFString, CFString, CFString, CFString) -> DarwinBoolean
    private static func find<T>(_ symbol: String, as type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbol).map { unsafeBitCast($0, to: type) }
    }
    private static let copy = find("_CFPreferencesCopyValueWithContainer", as: Copy.self)
    private static let store = find("_CFPreferencesSetValueWithContainer", as: Store.self)
    private static let sync = find("_CFPreferencesSynchronizeWithContainer", as: Sync.self)

    /// 今の表。許可がないときは nil。
    static func table() -> [String: Double]? {
        openSaved()
        let table = raw().compactMapValues { ($0 as? NSNumber)?.doubleValue }
        return table.isEmpty ? nil : table
    }
    private static func raw() -> [String: Any] {
        copy?(name, domain, user, host, folder.path as CFString)?.takeRetainedValue() as? [String: Any] ?? [:]
    }

    /// 渡した分だけを書き換える。その間に macOS が足したものや、数字でないものは、そのまま残す。
    static func write(_ table: [String: Double], removing gone: [String] = []) -> Bool {
        guard let store, let sync else { return false }
        let all = raw().filter { !isOwn($0.key) }.merging(table) { $1 }.filter { !gone.contains($0.key) }
        store(name, all as CFDictionary, domain, user, host, folder.path as CFString)
        return sync(domain, user, host, folder.path as CFString).boolValue
    }

    static func key(_ bundle: String, _ item: String) -> String { "status:\(bundle)::\(item)" }
    static func isOwn(_ key: String) -> Bool { key.hasPrefix(self.key(Bundle.main.bundleIdentifier ?? "", "")) }
    /// 箱に出せない、macOS のアイコン。入力ソースだけは、ほかのアプリと同じに扱える。
    static func isSystem(_ key: String) -> Bool {
        key.hasPrefix("module:") || key.hasPrefix("status:com.apple.") && !key.hasPrefix("status:com.apple.TextInputMenuAgent:")
    }

    /// そのアプリのアイコンの名前。識別子のほか、実行ファイルの名前で入っていることもある。
    static func keys(of id: String, pid: pid_t, in table: [String: Double]) -> [String] {
        let bundle = id.split(separator: "#").first.map(String.init) ?? id
        let program = NSRunningApplication(processIdentifier: pid)?.executableURL?.lastPathComponent
        let found = table.keys.filter { $0.hasPrefix(key(bundle, "")) }
        if found.isEmpty, let program {
            let named = table.keys.filter { $0.hasPrefix(key(program, "")) }
            if !named.isEmpty { return named }
        }
        return found.isEmpty ? [key(bundle, "Item-0")] : found   // まだ表にないものは、名前を付けていないときの決まった名前で足す
    }

    /// 開いたアプリのアイコンを探すときに、「«」の右隣へ動かしてみる名前。1組ずつ試す。
    /// 見える側に置いてあるアプリは、自分で出てくるので、試さない。
    /// 表にまだないアプリは、名前を付けていないときの決まった名前で試す。識別子で入るアプリと、実行ファイルの名前で入るアプリがある。
    static func probes(bundle: String, program: String?, leftOf own: String, in table: [String: Double]) -> [[String]] {
        guard let base = table[own] else { return [] }
        let names = [bundle] + (program.map { [$0] } ?? [])
        for name in names {
            let known = table.keys.filter { $0.hasPrefix(key(name, "")) }
            guard !known.isEmpty else { continue }
            let tucked = known.filter { table[$0]! > base }.sorted()
            return tucked.isEmpty ? [] : [tucked]
        }
        var seen: Set<String> = []
        return names.map { key($0, "Item-0") }.filter { seen.insert($0).inserted }.map { [$0] }
    }

    // MARK: 許可

    /// フォルダを選んでもらう。最初からそのフォルダを開いておくので、「許可」を押すだけで済む。
    /// やめたときは nil。許可されたのに表を読めないときは false。
    static func askAccess() -> Bool? {
        NSApp.comeFront()
        let panel = NSOpenPanel()
        panel.message = "アイコンを出し入れするには、macOS が並び順を入れているフォルダ（com.apple.MenuBar）の許可が必要です。\nこのまま「許可」を押してください。最初の1回だけです。"
        panel.prompt = "許可"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        while panel.runModal() == .OK {
            let url = panel.url ?? folder
            guard url.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path else {   // 違うフォルダなら、理由を伝えて選び直してもらう
                panel.message = "選ばれたのは「\(url.lastPathComponent)」でした。\n「com.apple.MenuBar」を開き直したので、そのまま「許可」を押してください。"
                panel.directoryURL = folder
                continue
            }
            _ = url.startAccessingSecurityScopedResource()
            opened = url
            if let mark = try? url.bookmarkData(options: .withSecurityScope) { UserDefaults.standard.set(mark, forKey: "orderFolder") }
            return table() != nil
        }
        return nil
    }

    private static func openSaved() {
        guard opened == nil, let mark = UserDefaults.standard.data(forKey: "orderFolder") else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: mark, options: .withSecurityScope, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return }
        opened = url
    }
}
