import AppKit
import Darwin

enum FileOperations {
    /// 同名ファイルがあれば「名前 2.ext」のように連番を付ける
    static func uniqueDestination(for name: String, in folder: URL) -> URL {
        var dest = folder.appendingPathComponent(name)
        guard exists(dest) else { return dest }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var n = 2
        repeat {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            dest = folder.appendingPathComponent(candidate)
            n += 1
        } while exists(dest)
        return dest
    }

    /// ユーザーが確認でキャンセルした（エラー表示はしない）
    struct Cancelled: Error {}

    /// 同名の項目があったときの扱い
    enum Conflict { case replace, keepBoth, merge }

    /// 1 回の操作の中で「すべてに適用」を覚えておく（ファイルとフォルダで別）
    final class ConflictPolicy: @unchecked Sendable {
        let multiple: Bool
        private let progress: TransferProgress?
        private var remembered: [Bool: Conflict] = [:]

        init(applying choice: Conflict) {
            multiple = true
            progress = nil
            remembered = [false: choice, true: choice]
        }

        init(count: Int, progress: TransferProgress? = nil) {
            multiple = count > 1
            self.progress = progress
        }

        /// 同名の項目があるときにどうするか尋ねる。キャンセルなら Cancelled を投げる
        func resolve(_ source: URL, existing: URL) throws -> Conflict {
            let isFolder = try EntryID.required(existing).isDirectory && EntryID.required(source).isDirectory
            if let choice = remembered[isFolder] { return choice }

            progress?.pause()
            defer { progress?.resume() }

            let result: (choice: Conflict?, remember: Bool) = Self.onMainSync {
                let alert = NSAlert()
                alert.messageText = localized(isFolder ? "conflict.folder" : "conflict.item", existing.lastPathComponent)
                alert.informativeText = isFolder
                    ? localized("conflict.folderDetail")
                    : localized("conflict.itemDetail")
                alert.addButton(withTitle: localized("conflict.replace"))
                if isFolder { alert.addButton(withTitle: localized("conflict.merge")) }
                alert.addButton(withTitle: localized("conflict.keepBoth"))
                alert.addButton(withTitle: localized("action.cancel"))
                if self.multiple {
                    alert.showsSuppressionButton = true
                    alert.suppressionButton?.title = localized("conflict.applyAll")
                }
                let response = alert.runModal()
                let buttons: [Conflict?] = isFolder ? [.replace, .merge, .keepBoth, nil] : [.replace, .keepBoth, nil]
                let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                let choice = buttons.indices.contains(index) ? buttons[index] : nil
                let remember = alert.suppressionButton?.state == .on
                return (choice, remember)
            }
            guard let choice = result.choice else { throw Cancelled() }
            if result.remember { remembered[isFolder] = choice }
            return choice
        }

        private static func onMainSync<T>(_ work: () -> T) -> T {
            if Thread.isMainThread { return work() }
            return DispatchQueue.main.sync(execute: work)
        }
    }

    static func copy(_ urls: [URL], to folder: URL, policy: ConflictPolicy? = nil, progress: TransferProgress? = nil) throws {
        try copy(urls, to: folder, policy: policy, progress: progress, measureFirst: true)
    }

    private static func copy(_ urls: [URL], to folder: URL, policy: ConflictPolicy?, progress: TransferProgress?, measureFirst: Bool) throws {
        if progress?.cancellation.isCancelled == true { throw Cancelled() }
        let folder = folder.resolvingSymlinksInPath()
        let urls = try topLevel(urls)
        guard !urls.isEmpty else { return }
        try validate(urls, in: folder)
        if measureFirst, let progress {
            let totals = try measure(urls, cancellation: progress.cancellation)
            progress.beginTransfer(totalBytes: totals.bytes, totalItems: totals.items)
        }
        let policy = policy ?? ConflictPolicy(count: urls.count, progress: progress)
        for url in urls {
            if progress?.cancellation.isCancelled == true { throw Cancelled() }
            try transfer(url, to: folder, move: false, policy: policy, progress: progress)
        }
    }

    static func move(_ urls: [URL], to folder: URL, policy: ConflictPolicy? = nil, progress: TransferProgress? = nil) throws {
        if progress?.cancellation.isCancelled == true { throw Cancelled() }
        let folder = folder.resolvingSymlinksInPath()
        let parent = try EntryID.required(folder)
        let targets = try topLevel(urls).filter {
            try EntryID.required($0.deletingLastPathComponent().resolvingSymlinksInPath()) != parent
        }
        guard !targets.isEmpty else { return }
        try validate(targets, in: folder)
        if let progress {
            let folderVolume = volumeIdentifier(of: folder)
            let crossVolume = targets.filter { !sameVolume($0, folderVolume: folderVolume) }
            if !crossVolume.isEmpty {
                let totals = try measure(crossVolume, cancellation: progress.cancellation)
                progress.beginTransfer(totalBytes: totals.bytes, totalItems: totals.items)
            }
        }
        let policy = policy ?? ConflictPolicy(count: targets.count, progress: progress)
        for url in targets {
            if progress?.cancellation.isCancelled == true { throw Cancelled() }
            // 読み出し専用のボリュームでは、結合時も含めて元の項目を削除しない。
            try transfer(url, to: folder, move: !isOnReadOnlyVolume(url), policy: policy, progress: progress)
        }
    }

    /// 1 項目をコピーまたは移動する。同名の項目があれば Finder と同じく確認する
    private static func transfer(_ url: URL, to folder: URL, move: Bool, policy: ConflictPolicy, progress: TransferProgress?) throws {
        if progress?.cancellation.isCancelled == true { throw Cancelled() }
        let fm = FileManager.default
        let source = try EntryID.required(url)
        var dest = folder.appendingPathComponent(url.lastPathComponent, isDirectory: false)
        var previous: EntryID?
        if let existing = try EntryID(dest) {
            if existing == source {
                if move { return }
                dest = uniqueDestination(for: url.lastPathComponent, in: folder)
            } else {
                switch try policy.resolve(url, existing: dest) {
                case .replace:
                    previous = existing
                case .keepBoth:
                    dest = uniqueDestination(for: url.lastPathComponent, in: folder)
                case .merge:
                    guard source.isDirectory, existing.isDirectory, try EntryID(dest) == existing else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                    let children = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                    try validate(children, in: dest)
                    for child in children {
                        try transfer(child, to: dest, move: move, policy: policy, progress: progress)
                    }
                    // 並行して追加された項目を再帰削除しない。
                    if move, rmdir(url.path) != 0, errno != ENOTEMPTY {
                        throw POSIXError(.init(rawValue: errno) ?? .EIO)
                    }
                    return
                }
            }
        }
        if progress?.cancellation.isCancelled == true { throw Cancelled() }
        if move, previous == nil, sameVolume(url, folderVolume: volumeIdentifier(of: folder)) {
            try fm.moveItem(at: url, to: dest)
            return
        }

        try stagedCopy(from: url, to: dest, replacing: previous, progress: progress)
        if move {
            guard try EntryID.required(url) == source else { throw CocoaError(.fileReadUnknown) }
            try fm.removeItem(at: url)
        }
    }

    /// 転送が完成するまで、宛先にも移動元にも手を付けない。
    private static func stagedCopy(from url: URL, to dest: URL, replacing previous: EntryID?, progress: TransferProgress?) throws {
        let fm = FileManager.default
        let folder = dest.deletingLastPathComponent()
        let source = try EntryID.required(url)
        let staging = folder.appendingPathComponent(".Lucenfolio-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let prepared = staging.appendingPathComponent("item", isDirectory: false)
        try copyEntry(from: url, to: prepared, progress: progress)
        if progress?.cancellation.isCancelled == true { throw Cancelled() }
        guard try EntryID.required(url) == source else { throw CocoaError(.fileReadUnknown) }
        try commit(prepared, to: dest, replacing: previous)
    }

    static func isOnReadOnlyVolume(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    private static func containsDestination(_ folder: URL, source: URL) -> Bool {
        // 運ぶ項目そのものがリンクなら、リンク先ではなくリンク自体を扱う。
        let parent = source.deletingLastPathComponent().resolvingSymlinksInPath()
        let path = parent.appendingPathComponent(source.lastPathComponent, isDirectory: false).path
        return folder.path == path || folder.path.hasPrefix(path + "/")
    }

    /// ドロップの進捗表示と実際の転送で同じ判定を使う。
    struct DropPlan: Sendable {
        private let folder: URL
        private var toMove: [URL] = []
        private var toCopy: [URL] = []
        var includesCopy: Bool { !toCopy.isEmpty }

        init?(_ urls: [URL], to folder: URL, forceCopy: Bool) {
            // DMG 内の Applications などは、リンク先のボリュームで判定する。
            self.folder = folder.resolvingSymlinksInPath()
            let volume = volumeIdentifier(of: self.folder)
            for url in urls {
                // 自分自身や子孫へのドロップは、ほかの選択項目も含めて中止する。
                if folder.standardizedFileURL.path == url.standardizedFileURL.path
                    || containsDestination(self.folder, source: url) { return nil }
                if !forceCopy, sameVolume(url, folderVolume: volume), !isOnReadOnlyVolume(url) {
                    toMove.append(url)
                } else {
                    toCopy.append(url)
                }
            }
        }

        func perform(progress: TransferProgress? = nil) throws {
            if progress?.cancellation.isCancelled == true { throw Cancelled() }
            let selected = try topLevel(toMove + toCopy)
            try validate(selected, in: folder)
            let kept = Set(selected)
            let toMove = self.toMove.filter(kept.contains)
            let toCopy = self.toCopy.filter(kept.contains)
            if let progress, !toCopy.isEmpty {
                let totals = try measure(toCopy, cancellation: progress.cancellation)
                progress.beginTransfer(totalBytes: totals.bytes, totalItems: totals.items)
            }
            let policy = ConflictPolicy(count: toMove.count + toCopy.count, progress: progress)
            try move(toMove, to: folder, policy: policy, progress: progress)
            try copy(toCopy, to: folder, policy: policy, progress: progress, measureFirst: false)
        }
    }

    private static func volumeIdentifier(of url: URL) -> NSObject? {
        try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
    }

    private static func sameVolume(_ url: URL, folderVolume: NSObject?) -> Bool {
        guard let folderVolume, let vol = volumeIdentifier(of: url) else { return false }
        return vol.isEqual(folderVolume)
    }

    /// 合計サイズと項目数を事前に数える（シンボリックリンクは辿らない）
    private static func measure(_ urls: [URL], cancellation: TransferCancellation?) throws -> (bytes: Int64, items: Int) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        var bytes: Int64 = 0
        var items = 0
        for url in urls {
            if cancellation?.isCancelled == true { throw Cancelled() }
            let v = try? url.resourceValues(forKeys: Set(keys))
            let isDir = v?.isDirectory == true
            let isSymlink = v?.isSymbolicLink == true
            if !isDir || isSymlink {
                bytes += Int64(v?.fileSize ?? 0)
                items += 1
                continue
            }
            if let enumerator = fm.enumerator(
                at: url,
                includingPropertiesForKeys: keys,
                options: [],
                errorHandler: { _, _ in true }
            ) {
                while let child = enumerator.nextObject() as? URL {
                    if cancellation?.isCancelled == true { throw Cancelled() }
                    let cv = try? child.resourceValues(forKeys: Set(keys))
                    if cv?.isDirectory != true || cv?.isSymbolicLink == true {
                        bytes += Int64(cv?.fileSize ?? 0)
                        items += 1
                    }
                }
            }
        }
        return (bytes, max(items, urls.count))
    }

    private final class CopyCallbackBox {
        let progress: TransferProgress?
        init(progress: TransferProgress?) { self.progress = progress }
    }

    /// 1 項目（ファイル／フォルダ／シンボリックリンク）を進捗報告しながらコピーする
    private static func copyEntry(from src: URL, to dst: URL, progress: TransferProgress?) throws {
        if progress?.cancellation.isCancelled == true { throw Cancelled() }
        let fm = FileManager.default
        let v = try src.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey])
        let isSymlink = v.isSymbolicLink == true
        let isDir = v.isDirectory == true

        if isSymlink {
            progress?.beginItem(name: src.lastPathComponent)
            let target = try fm.destinationOfSymbolicLink(atPath: src.path)
            try fm.createSymbolicLink(atPath: dst.path, withDestinationPath: target)
            progress?.finishItem(bytes: Int64(v.fileSize ?? 0))
            return
        }

        if isDir {
            try fm.createDirectory(at: dst, withIntermediateDirectories: false)
            let children = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil, options: [])
            for child in children {
                try copyEntry(from: child, to: dst.appendingPathComponent(child.lastPathComponent), progress: progress)
            }
            // ディレクトリ自体のタイムスタンプ・拡張属性・権限を最後に反映する
            _ = copyfile(src.path, dst.path, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_NOFOLLOW))
            return
        }

        let fileSize = Int64(v.fileSize ?? 0)
        progress?.beginItem(name: src.lastPathComponent)

        if v.isRegularFile == false {
            try fm.copyItem(at: src, to: dst)
            progress?.finishItem(bytes: fileSize)
            return
        }

        try copyRegularFile(from: src, to: dst, progress: progress)
        progress?.finishItem(bytes: fileSize)
    }

    /// copyfile(3) で 1 ファイルをコピーする（同一 APFS ならクローン、それ以外は進捗コールバック付きデータコピー）
    private static func copyRegularFile(from src: URL, to dst: URL, progress: TransferProgress?) throws {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }

        var ctxPtr: UnsafeMutableRawPointer?
        if let progress, let state {
            let box = CopyCallbackBox(progress: progress)
            let ptr = Unmanaged.passRetained(box).toOpaque()
            ctxPtr = ptr
            let callback: copyfile_callback_t = { what, stage, state, _, _, ctx in
                guard let ctx else { return COPYFILE_CONTINUE }
                let box = Unmanaged<CopyCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
                if box.progress?.cancellation.isCancelled == true { return COPYFILE_QUIT }
                if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS, let state {
                    var copied: off_t = 0
                    copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                    box.progress?.updateCurrentFile(copiedBytes: Int64(copied))
                }
                return COPYFILE_CONTINUE
            }
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), ptr)
        }
        defer {
            if let ctxPtr { Unmanaged<CopyCallbackBox>.fromOpaque(ctxPtr).release() }
        }

        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE | COPYFILE_NOFOLLOW | COPYFILE_EXCL)
        let rc = copyfile(src.path, dst.path, state, flags)
        let err = errno
        if progress?.cancellation.isCancelled == true { throw Cancelled() }
        if rc != 0 {
            if err == ECANCELED { throw Cancelled() }
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(err),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(err))]
            )
        }
    }

    static func rename(_ url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            throw CocoaError(.fileWriteInvalidFileName, userInfo: [NSLocalizedDescriptionKey: localized("file.invalidName")])
        }
        let dest = url.deletingLastPathComponent().appendingPathComponent(trimmed)
        if dest == url { return url }
        try FileManager.default.moveItem(at: url, to: dest)
        return Self.listed(dest)
    }

    /// 一覧に並ぶ項目と同じ形の URL（フォルダは末尾に / が付く）。選択や名前変更の対象の照合に使う
    private static func listed(_ url: URL) -> URL {
        let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        return URL(fileURLWithPath: url.path, isDirectory: isDirectory)
    }

    /// 確認中に選択や一覧が変わっても、操作開始時の項目だけを対象にする。
    struct PendingDeletion: Identifiable {
        let id = UUID()
        fileprivate let items: [(url: URL, id: EntryID)]

        var confirmationTitle: String {
            if items.count == 1 {
                return localized("delete.one", items[0].url.lastPathComponent)
            }
            return localized("delete.many", items.count)
        }

        var confirmationMessage: String {
            localized(items.count == 1 ? "delete.warningOne" : "delete.warningMany")
        }

        func deletePermanently() throws {
            for (url, original) in items {
                guard try EntryID.required(url) == original else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [
                        NSLocalizedDescriptionKey: localized("delete.changed", url.lastPathComponent)
                    ])
                }
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    /// ゴミ箱非対応の項目だけを確認対象として返す。権限不足や通信エラーは呼び出し元へ返す。
    static func trash(
        _ urls: [URL],
        moveToTrash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) throws -> PendingDeletion? {
        var pending: [(url: URL, id: EntryID)] = []
        for url in try topLevel(urls) {
            let id = try EntryID.required(url)
            do {
                try moveToTrash(url)
            } catch CocoaError.featureUnsupported {
                pending.append((url, id))
            }
        }
        return pending.isEmpty ? nil : PendingDeletion(items: pending)
    }

    static func newFolder(in folder: URL) throws -> URL {
        let dest = uniqueDestination(for: localized("file.newFolder"), in: folder)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
        return listed(dest)
    }

    /// 各項目を同じフォルダ内に複製する（Finder と同じく「〜のコピー」「〜のコピー2」…）
    static func duplicate(_ urls: [URL], progress: TransferProgress? = nil) throws -> [URL] {
        let urls = try topLevel(urls)
        if let progress {
            let totals = try measure(urls, cancellation: progress.cancellation)
            progress.beginTransfer(totalBytes: totals.bytes, totalItems: totals.items)
        }
        var created: [URL] = []
        for url in urls {
            if progress?.cancellation.isCancelled == true { throw Cancelled() }
            let dest = duplicateDestination(for: url)
            try stagedCopy(from: url, to: dest, replacing: nil, progress: progress)
            created.append(listed(dest))
        }
        return created
    }

    /// 通常のフォルダでは拡張子を分離せず、ファイルとパッケージでは拡張子の前に複製名を付ける。
    private static func duplicateDestination(for url: URL) -> URL {
        let folder = url.deletingLastPathComponent()
        let name = url.lastPathComponent
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let isPlainFolder = (values?.isDirectory == true) && (values?.isPackage != true)
        let ext = isPlainFolder ? "" : (name as NSString).pathExtension
        let rawBase = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        let suffix = localized("file.copySuffix")
        let numberedSuffix = localized("file.numberedCopySuffix")
        let base = strippingCopySuffix(rawBase, suffix: suffix, numberedSuffix: numberedSuffix)
        let ending = ext.isEmpty ? "" : ".\(ext)"
        var dest = folder.appendingPathComponent(base + suffix + ending)
        var n = 2
        while exists(dest) {
            dest = folder.appendingPathComponent(base + numberedSuffix + String(n) + ending)
            n += 1
        }
        return dest
    }

    /// 「のコピー2」と「 copy 2」では数字の前の空白が異なる。
    private static func strippingCopySuffix(_ name: String, suffix: String, numberedSuffix: String) -> String {
        let text = String(name.reversed().drop { $0.isASCII && $0.isNumber }.reversed())
        let marker = text == name ? suffix : numberedSuffix
        guard text.hasSuffix(marker), text.count > marker.count else { return name }
        return String(text.dropLast(marker.count))
    }

    /// 選択項目を ZIP に圧縮する。1 件なら「元の名前.zip」、複数なら「アーカイブ.zip」（同名があれば連番）
    static func compress(_ items: [(url: URL, name: String)], in folder: URL, progress: TransferProgress? = nil) throws -> URL {
        guard !items.isEmpty else { throw Cancelled() }
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: folder.path) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        // リスト展開で親フォルダとその中身を同時に選んだ場合、中身を重複して入れない
        let paths = items.map { $0.url.standardizedFileURL.path }
        let filtered = items.enumerated().filter { i, _ in
            let path = paths[i]
            return !paths.enumerated().contains { j, other in
                i != j && path.hasPrefix(other.hasSuffix("/") ? other : other + "/")
            }
        }.map(\.element)

        progress?.beginTransfer(totalBytes: 0, totalItems: filtered.count)
        let archiveName = filtered.count == 1 ? "\(filtered[0].name).zip" : localized("file.archive")
        let workDir: URL
        if let replacement = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true) {
            workDir = replacement
        } else {
            workDir = fm.temporaryDirectory.appendingPathComponent("Lucenfolio-compress-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(at: workDir) }

        let tempZip = workDir.appendingPathComponent("archive.zip")
        let first = filtered[0]
        if filtered.count == 1, first.name == first.url.lastPathComponent,
           try first.url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false {
            let url = first.url
            let isDir = try EntryID.required(url).isDirectory
            var args = ["-c", "-k", "--sequesterRsrc"]
            if isDir { args.append("--keepParent") }
            args += [url.path, tempZip.path]
            try runDitto(args, cancellation: progress?.cancellation)
        } else {
            let staging = workDir.appendingPathComponent("staging", isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
            for item in filtered {
                if progress?.cancellation.isCancelled == true { throw Cancelled() }
                let dest = uniqueDestination(for: item.name, in: staging)
                try copyEntry(from: item.url, to: dest, progress: progress)
            }
            try runDitto(["-c", "-k", "--sequesterRsrc", staging.path, tempZip.path], cancellation: progress?.cancellation)
        }

        if progress?.cancellation.isCancelled == true { throw Cancelled() }
        let dest = uniqueDestination(for: archiveName, in: folder)
        try fm.moveItem(at: tempZip, to: dest)
        return listed(dest)
    }

    private static func runDitto(_ arguments: [String], cancellation: TransferCancellation? = nil) throws {
        if cancellation?.isCancelled == true { throw Cancelled() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        let stderr = Pipe()
        process.standardError = stderr
        cancellation?.addCancelHandler {
            if process.isRunning { process.terminate() }
        }
        try process.run()
        let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if cancellation?.isCancelled == true { throw Cancelled() }
        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSLocalizedDescriptionKey: message.isEmpty ? localized("file.compressFailed") : message
            ])
        }
    }
}
