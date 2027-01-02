import AppKit
import Observation

/// ゴミ箱に入れた項目の記録。最後に入れた分から順に、元の場所へ戻す（アプリの終了まで有効）
@MainActor
@Observable
final class TrashHistory {
    static let shared = TrashHistory()

    struct Item {
        let original: URL
        let trashed: URL
        /// ゴミ箱に入れた実体。空にした後に同じ名前で入った別の項目と取り違えないために確かめる
        let id: FileOperations.EntryID?

        init(original: URL, trashed: URL) {
            self.original = original
            self.trashed = trashed
            id = try? FileOperations.EntryID(trashed)
        }

        var isInTrash: Bool {
            guard let id else { return false }
            return (try? FileOperations.EntryID(trashed)) == id
        }
    }

    private var batches: [[Item]] = []
    var canUndo: Bool { !batches.isEmpty }

    /// 1 回の操作でゴミ箱に入れた項目をまとめて覚える
    func record(_ items: [Item]) {
        if !items.isEmpty { batches.append(items) }
    }

    /// 直前に入れた項目を戻し、戻した場所を返す。同じ名前の項目があるときは番号を付け、上書きしない。
    /// 戻せなかった項目は記録に残す（フォルダを作り直すなどして、もう一度試せる）
    func undo() -> (restored: [URL], error: Error?) {
        guard let batch = batches.popLast() else { return ([], nil) }
        var restored: [URL] = []
        var remaining: [Item] = []
        var failure: Error?
        for item in batch {
            do {
                guard item.isInTrash else {
                    // 空にされたものは、もう戻せないので記録からも外す
                    failure = Self.error("trash.gone", item.original.lastPathComponent)
                    continue
                }
                let folder = item.original.deletingLastPathComponent()
                guard FileOperations.exists(folder) else {
                    throw Self.error("trash.noFolder", item.original.lastPathComponent, folder.path)
                }
                let destination = FileOperations.exists(item.original)
                    ? FileOperations.uniqueDestination(for: item.original.lastPathComponent, in: folder) : item.original
                try FileManager.default.moveItem(at: item.trashed, to: destination)
                restored.append(FileOperations.listed(destination))
            } catch {
                failure = error
                remaining.append(item)
            }
        }
        record(remaining)
        return (restored, failure)
    }

    /// 空にされて、もう戻せない項目を記録から外す
    func prune() {
        batches = batches.map { $0.filter(\.isInTrash) }.filter { !$0.isEmpty }
    }

    private static func error(_ key: String, _ arguments: String...) -> Error {
        let message = arguments.count == 1 ? localized(key, arguments[0]) : localized(key, arguments[0], arguments[1])
        return CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

enum Trash {
    /// ホームのゴミ箱。中身の読み取りには「フルディスクアクセス」の許可がいる
    static let home = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash", directoryHint: .isDirectory)

    static var isReadable: Bool { (try? FileManager.default.contentsOfDirectory(atPath: home.path)) != nil }

    /// Finder の「ゴミ箱」と同じく、外部ディスクと iCloud Drive のゴミ箱も対象にする
    static func folders() -> [URL] {
        let fm = FileManager.default
        let volumes = (fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey], options: [.skipHiddenVolumes]) ?? [])
            .filter { $0.path != "/" && (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]))?.volumeIsLocal == true }
            .map { $0.appending(path: ".Trashes/\(getuid())", directoryHint: .isDirectory) }
        return [home, ICloudDrive.cloudDocs.appending(path: ".Trash", directoryHint: .isDirectory)] + volumes
    }

    /// 空にするときに消す項目。.DS_Store は Finder が管理する表示情報なので数えない
    static func contents(of folders: [URL]) -> [URL] {
        folders.flatMap { folder -> [URL] in
            // 外部ディスクのゴミ箱がリンクにすり替わっていても、リンク先の中身を消さない
            guard [folder, folder.deletingLastPathComponent()].allSatisfy({
                (try? FileOperations.EntryID($0))?.isDirectory == true
            }) else { return [] }
            return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        }.filter { $0.lastPathComponent != ".DS_Store" }
    }

    /// 確認した項目だけを完全に削除し、消せたものと最初のエラーを返す。消せないものがあっても残りは続ける
    static func delete(_ items: [URL]) -> (deleted: [URL], error: Error?) {
        var deleted: [URL] = []
        var failure: Error?
        for item in items {
            do {
                try FileManager.default.removeItem(at: item)
                deleted.append(item)
            } catch { failure = failure ?? error }
        }
        return (deleted, failure)
    }

    @MainActor private static var isEmptying = false

    /// 確認してからゴミ箱を空にする
    @MainActor static func empty() {
        guard !isEmptying else { return }
        guard isReadable else { showAccessHelp(); return }
        let items = contents(of: folders())
        let alert = NSAlert()
        guard !items.isEmpty else {
            alert.messageText = localized("trash.empty")
            alert.runModal()
            return
        }
        alert.alertStyle = .critical
        alert.messageText = localized("trash.confirm")
        alert.informativeText = localized(items.count == 1 ? "trash.confirmOne" : "trash.confirmMany", items.count)
        // Return で消えないように、キャンセルを既定にする
        alert.addButton(withTitle: localized("action.cancel"))
        let button = alert.addButton(withTitle: localized("trash.emptyAction"))
        button.hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        isEmptying = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { delete(items) }.value
            isEmptying = false
            TrashHistory.shared.prune()
            guard let error = result.error else { return }
            let alert = NSAlert()
            alert.messageText = localized("trash.failed", items.count - result.deleted.count)
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    /// 権限がないときの案内。許可しなくても、Finder で開けば中身を扱える
    @MainActor static func showAccessHelp() {
        let alert = NSAlert()
        alert.messageText = localized("trash.noAccess")
        alert.informativeText = localized("trash.noAccessDetail")
        alert.addButton(withTitle: localized("trash.openSettings"))
        alert.addButton(withTitle: localized("trash.openInFinder"))
        alert.addButton(withTitle: localized("action.cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
        case .alertSecondButtonReturn:
            NSWorkspace.shared.open([home], withApplicationAt: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
        default: break
        }
    }
}
