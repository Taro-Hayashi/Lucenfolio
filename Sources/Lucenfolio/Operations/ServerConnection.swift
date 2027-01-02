import AppKit
import NetFS
import Observation

/// smb:// などの URL を指定して共有をマウントする。認証ダイアログは OS が出す。
/// マウントされた共有は didMount 通知でサイドバーの「場所」に自動で現れる
@MainActor
@Observable
final class ServerConnection {
    static let shared = ServerConnection()
    private static let lastURLKey = "lastServerURL"
    private static let savedKey = "savedServerURLs"

    private let defaults: UserDefaults

    /// 最後に接続した URL（次回の初期値）
    private(set) var lastURL: String {
        didSet { defaults.set(lastURL, forKey: Self.lastURLKey) }
    }
    /// よく使うサーバ（Finder の「よく使うサーバ」と同じ役割）
    private(set) var saved: [String] {
        didSet { defaults.set(saved, forKey: Self.savedKey) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let last = defaults.string(forKey: Self.lastURLKey)
        let entries = defaults.stringArray(forKey: Self.savedKey) ?? []
        let clean = last.map(Self.normalized) ?? ""
        lastURL = clean.isEmpty ? "smb://" : clean
        var seen = Set<String>()
        saved = entries.map(Self.normalized).filter { !$0.isEmpty && seen.insert($0).inserted }
        // 初期化中は didSet が呼ばれないので、旧版の履歴もここで書き換える。
        if let last, last != lastURL { defaults.set(lastURL, forKey: Self.lastURLKey) }
        if saved != entries { defaults.set(saved, forKey: Self.savedKey) }
    }

    func save(_ text: String) {
        let url = Self.normalized(text)
        if !url.isEmpty, !saved.contains(url) { saved.append(url) }
    }

    func remove(_ url: String) { saved.removeAll { $0 == url } }

    /// スキームを省いたら smb:// を補う
    static func normalized(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let string = trimmed.contains("://") ? trimmed : "smb://" + trimmed
        guard var parts = URLComponents(string: string),
              let host = parts.host, !host.isEmpty else { return "" }
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        return parts.url?.absoluteString ?? ""
    }

    /// URL をマウントし、失敗したときはエラー文を、成功したときはマウント先を返す。
    /// 共有名のない URL では、どの共有を使うかを OS が尋ねる
    func mount(_ text: String, remember: Bool = true, completion: @escaping @MainActor (String?, URL?) -> Void) {
        let string = Self.normalized(text)
        guard let url = URL(string: string), url.host != nil else {
            completion(localized("server.invalid"), nil)
            return
        }
        if remember { lastURL = string }
        // 認証（キーチェーンかダイアログ）とマウント先の選択は OS に任せる。同期版は呼び出し元を待たせるので別スレッドで
        Task.detached {
            let open = NSMutableDictionary(dictionary: [kNAUIOptionKey as String: kNAUIOptionAllowUI])
            var mounts: Unmanaged<CFArray>?
            let status = NetFSMountURLSync(url as CFURL, nil, nil, nil, open, nil, &mounts)
            let points = mounts?.takeRetainedValue() as? [String]
            await completion(status == 0 || status == EEXIST ? nil : Self.message(for: status),
                             points?.first.map { URL(fileURLWithPath: $0, isDirectory: true) })
        }
    }

    private static func message(for status: Int32) -> String {
        switch status {
        case ECANCELED: localized("server.cancelled")
        case EAUTH, EACCES: localized("server.authFailed")
        case ENOENT, EHOSTUNREACH, ETIMEDOUT: localized("server.unreachable")
        default: localized("server.failed", String(cString: strerror(status)))
        }
    }
}
