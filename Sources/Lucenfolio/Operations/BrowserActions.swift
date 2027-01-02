import AppKit

/// BrowserModel から呼ぶファイル操作（失敗はエラー表示に回す）
extension BrowserModel {
    private func perform(_ body: () throws -> Void) {
        do { try body() } catch is FileOperations.Cancelled {} catch { errorMessage = error.localizedDescription }
        reload()
    }

    func copySelection() { Pasteboard.write(selectedURLs) }

    func paste(move: Bool) {
        let urls = Pasteboard.read()
        guard !urls.isEmpty else { return }
        let folder = currentFolder
        let kind: TransferJob.Kind = move && !urls.allSatisfy(FileOperations.isOnReadOnlyVolume) ? .move : .copy
        let title = FileTransferManager.title(for: kind, names: urls.map(\.lastPathComponent))
        runTransfer(kind: kind, title: title) { progress in
            if move {
                try FileOperations.move(urls, to: folder, progress: progress)
            } else {
                try FileOperations.copy(urls, to: folder, progress: progress)
            }
        }
    }

    /// バックグラウンドでファイル転送を実行し、進捗・残り時間を FileTransferManager へ出す
    private func runTransfer<T: Sendable>(
        kind: TransferJob.Kind,
        title: String,
        operation: @escaping @Sendable (TransferProgress) throws -> T,
        onSuccess: (@MainActor (BrowserModel, T) -> Void)? = nil
    ) {
        let (job, progress) = FileTransferManager.shared.start(kind: kind, title: title)
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try operation(progress) }
            }.value
            FileTransferManager.shared.finish(job)
            self?.reload()
            switch result {
            case .success(let value):
                if let self { onSuccess?(self, value) }
            case .failure(let error):
                Self.showTransferFailure(error)
            }
        }
    }

    /// タブを閉じたり切り替えたりしても失敗を通知する。
    private static func showTransferFailure(_ error: Error) {
        guard !(error is FileOperations.Cancelled) else { return }
        NSAlert(error: error).runModal()
    }

    /// 選択中の項目（iCloud Drive のアプリのフォルダは除く）
    private var editableSelection: [FileItem] { items.filter { selection.contains($0.id) && !$0.isPinned } }

    func trashSelection() {
        guard pendingDeletion == nil else { return }
        let urls = editableSelection.map(\.url)
        guard !urls.isEmpty else { return }
        // 途中で失敗しても、それまでに入れた項目は戻せるようにする
        var trashed: [TrashHistory.Item] = []
        selectNextAfterDeleting {
            perform {
                defer { TrashHistory.shared.record(trashed) }
                pendingDeletion = try FileOperations.trash(urls) { url in
                    var result: NSURL?
                    try FileManager.default.trashItem(at: url, resultingItemURL: &result)
                    if let result { trashed.append(.init(original: url, trashed: result as URL)) }
                }
            }
        }
    }

    /// 直前にゴミ箱へ入れた項目を元の場所に戻し、表示中のフォルダにあれば選択する
    func undoTrash() {
        let result = TrashHistory.shared.undo()
        perform { if let error = result.error { throw error } }
        reveal(result.restored)
    }

    func openTrash() {
        if Trash.isReadable { go(to: Trash.home) } else { Trash.showAccessHelp() }
    }

    func confirmDeletion(_ request: FileOperations.PendingDeletion) {
        guard pendingDeletion?.id == request.id else { return }
        pendingDeletion = nil
        selectNextAfterDeleting { perform { try request.deletePermanently() } }
    }

    func duplicateSelection() {
        let urls = editableSelection.map(\.url)
        guard !urls.isEmpty else { return }
        let title = FileTransferManager.title(for: .duplicate, names: urls.map(\.lastPathComponent))
        runTransfer(kind: .duplicate, title: title) { progress in
            try FileOperations.duplicate(urls, progress: progress)
        } onSuccess: { model, created in
            let visible = Set(created).intersection(model.items.map(\.id))
            if !visible.isEmpty { model.selection = visible }
        }
    }

    func compressSelection() {
        let selected = items.filter { selection.contains($0.id) }
        guard !selected.isEmpty else { return }
        // 全項目が同じ実フォルダ内にあればそこへ、展開で複数階層にまたがる場合や iCloud Drive のアプリフォルダは現在のフォルダへ作る
        let parents = Set(selected.map { $0.url.deletingLastPathComponent().standardizedFileURL })
        let folder = (!selected.contains(where: \.isPinned) && parents.count == 1)
            ? selected[0].url.deletingLastPathComponent()
            : currentFolder
        let targets = selected.map { (url: $0.url, name: $0.isPinned ? $0.name : $0.url.lastPathComponent) }
        let title = FileTransferManager.title(for: .compress, names: targets.map(\.name))
        runTransfer(kind: .compress, title: title) { progress in
            try FileOperations.compress(targets, in: folder, progress: progress)
        } onSuccess: { model, archive in
            if model.items.contains(where: { $0.id == archive }) {
                model.selection = [archive]
            }
        }
    }

    func makeNewFolder() {
        perform {
            let url = try FileOperations.newFolder(in: currentFolder)
            selection = [url]
            renaming = url
            renameText = url.lastPathComponent
        }
    }

    func beginRename() {
        if selection.count == 1, let item = editableSelection.first {
            renameText = item.url.lastPathComponent
            renaming = item.id
        }
    }

    /// 名前変更を終える。Finder と同じく、Return だけでなくテキスト欄からフォーカスが外れたときも確定する
    func finishRename() {
        guard let url = renaming else { return }
        renaming = nil
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != url.lastPathComponent else { return }
        perform {
            let newURL = try FileOperations.rename(url, to: name)
            selection = [newURL]
        }
    }

    func cancelRename() { renaming = nil }

    func toggleHidden() {
        showHidden.toggle()
        reload()
    }

    /// ドロップの瞬間にドラッグ用ペーストボードを直接読んで受け取る。
    /// 写真.app は file URL も載せるが、その先は保護されたライブラリ内で読めないので promise を優先する
    func dropFromDragPasteboard(into folder: URL) -> Bool {
        let pb = NSPasteboard(name: .drag)
        if let receivers = pb.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
           !receivers.isEmpty {
            receivePromisedFiles(receivers, into: folder)
            return true
        }
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        return drop(urls, into: folder)
    }

    func drop(_ urls: [URL], into folder: URL) -> Bool {
        let forceCopy = NSEvent.modifierFlags.contains(.option)
        guard let plan = FileOperations.DropPlan(urls, to: folder, forceCopy: forceCopy) else { return true }
        let kind: TransferJob.Kind = plan.includesCopy ? .copy : .move
        let title = FileTransferManager.title(for: kind, names: urls.map(\.lastPathComponent))
        runTransfer(kind: kind, title: title) { progress in
            try plan.perform(progress: progress)
        }
        return true
    }

    /// file promise（写真.app やメールなど、落とした先で初めて書き出されるファイル）を受け取る。
    /// 送り手はサンドボックスの都合で落とした先以外には書けないことがあるので、Finder と同じくそのフォルダへ直接受ける。
    /// 同名の項目があるときだけ、そのフォルダ内の隠し一時フォルダへ受けてから copy/move と同じ確認を経て移す
    func receivePromisedFiles(_ receivers: [NSFilePromiseReceiver], into folder: URL) {
        let fm = FileManager.default
        let names = receivers.flatMap(\.fileNames)
        let viaTemp = names.contains { FileOperations.exists(folder.appendingPathComponent($0)) }
        var destination = folder
        if viaTemp {
            destination = folder.appendingPathComponent(".Lucenfolio-receiving-\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: destination, withIntermediateDirectories: false)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }
        let queue = OperationQueue()
        let group = DispatchGroup()
        let lock = NSLock()
        var received: [URL] = []
        var failure: Error?
        for receiver in receivers {
            // reader は約束されたファイルごとに呼ばれるが、写真.app などは fileNames がこの時点で空のことがある。
            // 入れた数を超えて leave しないよう、受け手ごとに残りを数える
            var remaining = max(1, receiver.fileNames.count)
            for _ in 0..<remaining { group.enter() }
            receiver.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: queue) { url, error in
                lock.lock()
                defer { lock.unlock() }
                if let error { failure = error } else { received.append(url) }
                if remaining > 0 {
                    remaining -= 1
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            MainActor.assumeIsolated {
                defer {
                    if viaTemp { try? fm.removeItem(at: destination) }
                    self?.reload()
                }
                do {
                    if viaTemp { try FileOperations.move(received, to: folder) }
                    if let failure { throw failure }
                } catch {
                    Self.showTransferFailure(error)
                }
            }
        }
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(selectedURLs.isEmpty ? [currentFolder] : selectedURLs)
    }

    func showInfo() {
        let urls = selectedURLs
        ItemInfoPanel.shared.show(urls.isEmpty ? [currentFolder] : urls)
    }

    func showFolderInfo() {
        ItemInfoPanel.shared.show([currentFolder])
    }
}
