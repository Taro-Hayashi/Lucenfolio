import Foundation
import Darwin

extension FileOperations {
    /// 末尾のリンクは転送する項目そのもの。親の別名や大文字小文字の違いは実体で判定する。
    struct EntryID: Hashable {
        let device: dev_t
        let inode: ino_t
        let isDirectory: Bool

        init?(_ url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0 else {
                let code = errno
                if code == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            device = info.st_dev
            inode = info.st_ino
            isDirectory = info.st_mode & S_IFMT == S_IFDIR
        }

        static func required(_ url: URL) throws -> Self {
            guard let id = try Self(url) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
            }
            return id
        }
    }

    static func exists(_ url: URL) -> Bool {
        (try? EntryID(url)) != nil
    }

    private static func ancestors(of url: URL) throws -> Set<EntryID> {
        var folder = url.resolvingSymlinksInPath()
        var ids = Set<EntryID>()
        while true {
            ids.insert(try EntryID.required(folder))
            if folder.path == "/" { return ids }
            folder.deleteLastPathComponent()
        }
    }

    /// 展開リストで親子を同時に選んだ場合は親だけを処理する。別名のハードリンクは残す。
    static func topLevel(_ urls: [URL]) throws -> [URL] {
        var seen = Set<URL>()
        let unique = urls.filter { seen.insert($0.standardizedFileURL).inserted }
        guard unique.count > 1 else { return unique }
        let directories = try Set(unique.map(EntryID.required).filter(\.isDirectory))
        guard !directories.isEmpty else { return unique }
        var included: [URL: Bool] = [:]
        return try unique.filter { url in
            let parent = url.deletingLastPathComponent()
            if let known = included[parent] { return known }
            let keep = try directories.isDisjoint(with: ancestors(of: parent))
            included[parent] = keep
            return keep
        }
    }

    /// 変更を始める前に全項目を検証する。結合で新たに決まった宛先にも適用する。
    static func validate(_ urls: [URL], in folder: URL) throws {
        guard !urls.isEmpty else { return }
        let parents = try ancestors(of: folder)
        var sourceParents = Set<EntryID>()
        var checked = Set<URL>()
        for url in urls {
            let parent = url.deletingLastPathComponent()
            if checked.insert(parent).inserted {
                sourceParents.formUnion(try ancestors(of: parent))
            }
        }
        for url in urls {
            let source = try EntryID.required(url)
            let dest = folder.appendingPathComponent(url.lastPathComponent, isDirectory: false)
            if parents.contains(source) { throw overlapError }
            if let existing = try EntryID(dest), existing.isDirectory, existing != source,
               sourceParents.contains(existing) {
                throw overlapError
            }
        }
    }

    private static var overlapError: CocoaError {
        CocoaError(.fileWriteInvalidFileName, userInfo: [
            NSLocalizedDescriptionKey: "フォルダを自身の中に転送したり、移動元やコピー元を含むフォルダを置き換えたりできません。"
        ])
    }

    /// 転送先と同じボリュームに用意した項目を確定する。
    static func commit(_ prepared: URL, to dest: URL, replacing previous: EntryID?) throws {
        guard try EntryID(dest) == previous else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: dest.path])
        }
        if previous == nil {
            try FileManager.default.moveItem(at: prepared, to: dest)
        } else if previous?.isDirectory == false, try !EntryID.required(prepared).isDirectory {
            guard Darwin.rename(prepared.path, dest.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        } else {
            if renamex_np(prepared.path, dest.path, UInt32(RENAME_SWAP)) != 0 {
                let code = errno
                guard code == ENOTSUP || code == EOPNOTSUPP else {
                    throw POSIXError(.init(rawValue: code) ?? .EIO)
                }
                try replaceWithBackup(prepared, to: dest)
            }
            // 交換後の旧版は呼び出し元が一時フォルダごと片付ける。
        }
    }

    /// SMB など交換操作が使えない場合。復元が失敗しても退避先は自動削除しない。
    static func replaceWithBackup(_ prepared: URL, to dest: URL) throws {
        let fm = FileManager.default
        let backup = dest.deletingLastPathComponent()
            .appendingPathComponent(".Lucenfolio-backup-\(UUID().uuidString)", isDirectory: false)
        try fm.moveItem(at: dest, to: backup)
        do {
            try fm.moveItem(at: prepared, to: dest)
        } catch let installError {
            do {
                try fm.moveItem(at: backup, to: dest)
            } catch {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "「\(dest.lastPathComponent)」を復元できませんでした。元の項目は \(backup.path) に残っています。",
                    NSUnderlyingErrorKey: error
                ])
            }
            throw installError
        }
        try fm.removeItem(at: backup)
    }
}
