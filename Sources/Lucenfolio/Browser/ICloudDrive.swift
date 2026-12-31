import Foundation

/// Finder の「iCloud Drive」に当たる仮想フォルダ。実体は 1 つのフォルダではなく、
/// `com~apple~CloudDocs` の中身と、各アプリのコンテナの `Documents` をアプリ名のフォルダとして合成したもの
enum ICloudDrive {
    /// 仮想フォルダを表す URL（current に入れる。ファイルの URL ではない）
    static let root = URL(string: "lucenfolio://icloud-drive")!
    static let title = "iCloud Drive"

    private static let containers = FileManager.default.homeDirectoryForCurrentUser
        .appending(path: "Library/Mobile Documents", directoryHint: .isDirectory)
    /// ユーザーが直接置いたファイルのフォルダ（Finder で iCloud Drive の直下に見えるもの）
    static let cloudDocs = containers.appending(path: "com~apple~CloudDocs", directoryHint: .isDirectory)

    static func isRoot(_ url: URL) -> Bool { url == root }
    /// iCloud を使っている（CloudDocs がある）
    static var isAvailable: Bool { (try? cloudDocs.checkResourceIsReachable()) == true }

    /// 仮想フォルダの中身: CloudDocs の中身と、Finder に見えるアプリコンテナの Documents（アプリ名で表示）
    static func contents(showHidden: Bool) throws -> [FileItem] {
        var options: FileManager.DirectoryEnumerationOptions = []
        if !showHidden { options.insert(.skipsHiddenFiles) }
        let fm = FileManager.default
        var items = try fm.contentsOfDirectory(at: cloudDocs, includingPropertiesForKeys: FileItem.keys, options: options)
            .map { FileItem(url: $0) }
        let apps = (try? fm.contentsOfDirectory(at: containers, includingPropertiesForKeys: [.isHiddenKey], options: [])) ?? []
        for container in apps where container.lastPathComponent != "com~apple~CloudDocs" {
            // Finder と同じく、隠し属性のコンテナは出さない
            guard (try? container.resourceValues(forKeys: [.isHiddenKey]))?.isHidden != true else { continue }
            let documents = container.appending(path: "Documents", directoryHint: .isDirectory)
            guard (try? documents.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            items.append(FileItem(url: documents, name: fm.displayName(atPath: container.path), isPinned: true))
        }
        return items
    }

    /// そのフォルダの「上の階層」が仮想フォルダになるか（CloudDocs と、アプリコンテナの Documents）
    static func isTopLevel(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        if path == cloudDocs.standardizedFileURL.path { return true }
        let parent = url.deletingLastPathComponent()
        return url.lastPathComponent == "Documents"
            && parent.deletingLastPathComponent().standardizedFileURL.path == containers.standardizedFileURL.path
    }
}
