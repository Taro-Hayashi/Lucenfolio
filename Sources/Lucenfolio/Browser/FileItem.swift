import AppKit
import UniformTypeIdentifiers

/// NSWorkspace へのアイコンの問い合わせは遅いので、URL ごとにキャッシュする
private let iconCache = NSCache<NSURL, NSImage>()

struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isPackage: Bool
    let size: Int64
    let modified: Date
    let kind: String
    /// iCloud Drive の仮想フォルダに並べたアプリのフォルダ。名前変更やゴミ箱への移動はしない
    var isPinned = false

    var id: URL { url }
    /// フォルダとして中に入れるか（.appなどのパッケージは除く）
    var isBrowsable: Bool { isDirectory && !isPackage }
    var sizeText: String { isDirectory ? "--" : localizedByteCount(size) }

    /// 名前変更で最初に選択する範囲。Finder と同じく拡張子を除く。フォルダと「.gitignore」のような名前は全体にする
    var stemRange: NSRange {
        let name = url.lastPathComponent as NSString
        return NSRange(location: 0, length: isBrowsable ? name.length : (name.deletingPathExtension as NSString).length)
    }

    var icon: NSImage {
        let key = url as NSURL
        if let cached = iconCache.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        iconCache.setObject(image, forKey: key)
        return image
    }

    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey,
        .localizedNameKey, .localizedTypeDescriptionKey,
    ]
    /// 変更日の表示。今日なら時刻、昨日なら「昨日」、それ以外は日付
    var modifiedText: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(modified) { return Self.timeFormatter.string(from: modified) }
        if calendar.isDateInYesterday(modified) { return localized("column.yesterday") }
        return Self.dateFormatter.string(from: modified)
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = AppLanguage.current.locale
        f.dateFormat = AppLanguage.current == .japanese ? "HH:mm" : "h:mm a"
        return f
    }()
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = AppLanguage.current.locale
        f.dateFormat = AppLanguage.current == .japanese ? "yyyy/MM/dd" : "MM/dd/yyyy"
        return f
    }()

    /// name を指定すると表示名を差し替える（iCloud Drive のアプリのフォルダ）
    init(url: URL, name: String? = nil, isPinned: Bool = false) {
        let v = try? url.resourceValues(forKeys: Set(Self.keys))
        self.url = url
        self.name = name ?? v?.localizedName ?? url.lastPathComponent
        self.isPinned = isPinned
        // シンボリックリンクは Finder と同じく指す先で扱う（フォルダへのリンクはフォルダとして並べ、中に入れる）
        if v?.isSymbolicLink == true,
           let target = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) {
            isDirectory = target.isDirectory ?? false
            isPackage = target.isPackage ?? false
        } else {
            isDirectory = v?.isDirectory ?? false
            isPackage = v?.isPackage ?? false
        }
        size = Int64(v?.fileSize ?? 0)
        modified = v?.contentModificationDate ?? .distantPast
        kind = v?.localizedTypeDescription ?? ""
    }
}
