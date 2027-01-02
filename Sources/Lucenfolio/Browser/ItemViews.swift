import SwiftUI

/// 名前の表示、名前変更中はテキスト欄
struct ItemNameView: View {
    let item: FileItem
    let model: BrowserModel
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        if model.renaming == item.url {
            TextField(localized("column.name"), text: $model.renameText)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onAppear {
                    model.renameText = item.url.lastPathComponent
                    // Return キーの処理中にフォーカスを移すと本体に残るので、処理が終わってから移す
                    DispatchQueue.main.async { focused = true }
                }
                .onSubmit { model.finishRename() }
                .onExitCommand { model.cancelRename() }
                // 別の場所のクリックやウインドウの切り替えでフォーカスが外れたら確定する（Finder と同じ）
                .onChange(of: focused) { _, focused in
                    if focused { selectStem() } else { model.finishRename() }
                }
        } else {
            Text(item.name).lineLimit(1).truncationMode(.middle)
        }
    }

    /// テキスト欄はフォーカスを得ると全体を選択するので、その後で拡張子を選択から外す
    private func selectStem() {
        guard UserDefaults.standard.object(forKey: SettingsKey.renameStemOnly) as? Bool ?? true else { return }
        let name = item.url.lastPathComponent
        DispatchQueue.main.async {
            guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.string == name else { return }
            editor.setSelectedRange(item.stemRange)
        }
    }
}

/// 行・アイコン共通: クリック／ダブルクリック／ドラッグ元、フォルダならドロップ先
struct ItemInteraction: ViewModifier {
    let item: FileItem
    let model: BrowserModel
    /// リスト表示の展開用三角の左右の範囲。ここのクリックは展開に回す
    var disclosure: ClosedRange<CGFloat>? = nil
    /// 項目をつかめる左右の範囲（リスト表示の名前の列）。範囲外から始めたドラッグは band のラバーバンド選択にする
    var grab: ClosedRange<CGFloat>? = nil
    /// 名前の文字の左右の範囲。選択済みの項目のここをもう一度クリックすると名前変更になる
    var rename: ClosedRange<CGFloat>? = nil
    /// 名前の文字の上下の範囲（上端からの距離。アイコン表示で使う）。nil なら上下は問わない
    var renameVertical: ClosedRange<CGFloat>? = nil
    /// 項目そのものが占める矩形（上端基準。アイコン表示のサムネイルと名前）。外側のクリックは余白と同じ扱い
    /// （選択解除、ダブルクリックで上のフォルダへ移動、ドラッグでラバーバンド選択）
    var grabRect: CGRect? = nil
    var band: RubberBand? = nil
    @ViewState private var targeted = false

    func body(content: Content) -> some View {
        let clickable = content.overlay {
            // 名前変更中はテキスト欄にクリックを通す
            if model.renaming != item.url {
                ItemMouseHandler(item: item, model: model, disclosure: disclosure, grab: grab, rename: rename,
                                 renameVertical: renameVertical, grabRect: grabRect, band: band)
            }
        }
        if item.isBrowsable {
            clickable
                .fileDrop(model: model, into: item.url, isTargeted: $targeted)
                .background(targeted ? Theme.dropTarget : .clear, in: .rect(cornerRadius: 4))
        } else {
            clickable
        }
    }
}

/// マウス操作を AppKit で直接受け、SwiftUI のジェスチャ認識による遅れをなくす。
/// Finder と同じく mouseDown で即選択、ダブルクリックで開く、動かしたらドラッグを始める。
struct ItemMouseHandler: NSViewRepresentable {
    let item: FileItem
    let model: BrowserModel
    var disclosure: ClosedRange<CGFloat>? = nil
    var grab: ClosedRange<CGFloat>? = nil
    var rename: ClosedRange<CGFloat>? = nil
    var renameVertical: ClosedRange<CGFloat>? = nil
    var grabRect: CGRect? = nil
    var band: RubberBand? = nil

    func makeNSView(context: Context) -> HandlerView { HandlerView() }

    func updateNSView(_ view: HandlerView, context: Context) {
        view.item = item
        view.model = model
        view.disclosure = disclosure
        view.grab = grab
        view.rename = rename
        view.renameVertical = renameVertical
        view.grabRect = grabRect
        view.band = band
    }

    final class HandlerView: NSView, NSDraggingSource {
        var item: FileItem?
        var model: BrowserModel?
        var disclosure: ClosedRange<CGFloat>?
        var grab: ClosedRange<CGFloat>?
        var rename: ClosedRange<CGFloat>?
        var renameVertical: ClosedRange<CGFloat>?
        var grabRect: CGRect?
        var band: RubberBand?
        /// 項目の外（セルの余白）で押した。クリックなら選択解除、ドラッグならラバーバンド選択
        private var outside = false
        /// 押した時点で選択されていた（選択中の項目は行やセルのどこからでも運べる）
        private var wasSelected = false
        /// 名前のクリックで予約した名前変更（ダブルクリックの間隔を待ってから始める。2 回目のクリックが来たら取り消す）
        private var pendingRename: DispatchWorkItem?
        private var downPoint = NSPoint.zero
        private var downEvent: NSEvent?
        /// 名前以外の列から始めたドラッグをラバーバンド選択として band に渡している
        private var banding = false
        /// 選択済みの項目を押したときは複数ドラッグの可能性があるので、mouseUp まで単独選択にしない
        private var pendingClick = false
        private var dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// 右クリック（⌃クリック）は SwiftUI の contextMenu に渡す。
        /// Finder と同じく、未選択の項目ならその項目だけを選択してからメニューを出す
        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent,
               event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                if let item, let model, !model.selection.contains(item.id) {
                    model.requestFocus()
                    model.selection = [item.id]
                }
                return nil
            }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            guard let item, let model else { return }
            // 展開用の三角は選択せずに展開・畳む。このあとのマウス移動でドラッグを始めない
            if let disclosure, disclosure.contains(convert(event.locationInWindow, from: nil).x) {
                dragging = true
                model.toggleExpand(item)
                return
            }
            downPoint = event.locationInWindow
            downEvent = event
            dragging = false
            banding = false
            pendingClick = false
            model.requestFocus()
            pendingRename?.cancel()
            pendingRename = nil
            // Finder と同じく、選択中の項目は色の付いた範囲のどこからでも運べる（余白の判定をしない）
            wasSelected = model.selection.contains(item.id)
            if let grabRect, !wasSelected {
                let p = convert(event.locationInWindow, from: nil)
                outside = !grabRect.contains(CGPoint(x: p.x, y: bounds.height - p.y))
                if outside {
                    if event.clickCount == 2, event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]) {
                        outside = false
                        model.finishRename()
                        model.goUp()
                    }
                    return
                }
            } else {
                outside = false
            }
            if event.clickCount == 2 {
                if event.modifierFlags.contains(.command), item.isBrowsable, let openInNewTab = model.openInNewTab {
                    openInNewTab(item.url)
                } else if model.selection.contains(item.id) {
                    model.openSelection()
                } else {
                    model.open(item)
                }
                return
            }
            let plain = event.modifierFlags.isDisjoint(with: [.command, .shift])
            if plain, model.selection.contains(item.id) {
                pendingClick = true
            } else {
                model.click(item, flags: event.modifierFlags)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            if banding { band?.drag(with: event); return }
            guard !dragging, let item, let model else { return }
            let point = event.locationInWindow
            guard hypot(point.x - downPoint.x, point.y - downPoint.y) >= 4 else { return }
            dragging = true
            pendingClick = false
            // 名前の列の外（またはセルの余白）から始めたドラッグは項目を運ばず、ラバーバンド選択にする
            if let band, let downEvent,
               outside || (!wasSelected && (grab.map { !$0.contains(convert(downPoint, from: nil).x) } ?? false)) {
                banding = true
                band.begin(with: downEvent, model: model)
                band.drag(with: event)
                return
            }
            let urls = model.selection.contains(item.id) ? model.selectedURLs : [item.url]
            let origin = convert(event.locationInWindow, from: nil)
            let items = urls.enumerated().map { index, url in
                // 先頭の項目だけが全ファイルの旧形式（NSFilenamesPboardType）も書く。VLC など古い受け口のアプリ向け
                let dragItem = NSDraggingItem(pasteboardWriter: FileDragWriter(url: url, allPaths: index == 0 ? urls.map(\.path) : nil))
                let offset = CGFloat(min(index, 5)) * 3
                dragItem.setDraggingFrame(
                    NSRect(x: origin.x - 16 + offset, y: origin.y - 16 - offset, width: 32, height: 32),
                    contents: NSWorkspace.shared.icon(forFile: url.path))
                return dragItem
            }
            let session = beginDraggingSession(with: items, event: event, source: self)
            session.animatesToStartingPositionsOnCancelOrFail = true
        }

        override func mouseUp(with event: NSEvent) {
            if banding { banding = false; band?.end(); return }
            // 余白のクリックは選択解除（⌘・⇧なら何もしない）
            if outside {
                outside = false
                if !dragging, event.modifierFlags.isDisjoint(with: [.command, .shift]) { model?.selection.removeAll() }
                return
            }
            guard pendingClick, let item, let model else { return }
            pendingClick = false
            // Finder と同じく、1 件だけ選択済みの項目の名前をもう一度クリックすると名前変更（ダブルクリックでないと分かってから）
            let point = convert(event.locationInWindow, from: nil)
            let onName = (rename?.contains(point.x) ?? false)
                && (renameVertical?.contains(bounds.height - point.y) ?? true)
            let wasOnly = model.selection == [item.id]
            model.click(item, flags: event.modifierFlags)
            guard onName, wasOnly, event.clickCount == 1 else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, let model = self.model, model.selection == [item.id], model.renaming == nil else { return }
                model.beginRename()
            }
            pendingRename = work
            DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            [.copy, .move]
        }
    }
}

/// 選択項目に対する右クリックメニュー
/// target を指定すると、その項目を選択してから実行する（未選択の項目を右クリックした場合）
struct SelectionMenu: View {
    var target: Set<FileItem.ID>? = nil
    let model: BrowserModel

    var body: some View {
        let folder = singleFolder
        let commands = ContextMenuStore.shared.commands(.selection)
            .filter { folder != nil || ($0 != .openTab && $0 != .addSidebar) }
        ForEach(Array(MenuCommand.trimmed(commands).enumerated()), id: \.offset) { _, command in
            switch command {
            case .divider: Divider()
            case .openTab: Button(command.title) { if let folder { model.openInNewTab?(folder) } }
            case .addSidebar: Button(command.title) { if let folder { SidebarStore.shared.addFavorite(folder) } }
            case .paste: Button(command.title) { model.paste(move: false) }.disabled(Pasteboard.read().isEmpty)
            case .newFolder: Button(command.title) { model.makeNewFolder() }
            case .undoTrash: Button(command.title) { model.undoTrash() }.disabled(!TrashHistory.shared.canUndo)
            default: Button(command.title) { run { perform(command) } }
            }
        }
    }

    private func perform(_ command: MenuCommand) {
        switch command {
        case .open: model.openSelection()
        case .quickLook: QuickLook.shared.toggle(model)
        case .trash: model.trashSelection()
        case .info: model.showInfo()
        case .rename: model.beginRename()
        case .compress: model.compressSelection()
        case .duplicate: model.duplicateSelection()
        case .copy: model.copySelection()
        case .copyPath: Pasteboard.writePaths(model.selectedURLs)
        case .reveal: model.revealInFinder()
        case .openTab, .addSidebar, .paste, .newFolder, .undoTrash, .openTrash, .emptyTrash, .sort, .showHidden,
             .reload, .divider: break
        }
    }

    /// 対象がフォルダ1件のときだけ、そのURL
    private var singleFolder: URL? {
        let ids = target ?? model.selection
        guard ids.count == 1, let id = ids.first,
              let item = model.items.first(where: { $0.id == id }), item.isBrowsable else { return nil }
        return item.url
    }

    private func run(_ action: () -> Void) {
        if let target { model.selection = target }
        action()
    }
}

/// 何もないところの右クリックメニュー
struct BackgroundMenu: View {
    let model: BrowserModel

    var body: some View {
        let commands = MenuCommand.trimmed(ContextMenuStore.shared.commands(.background))
        ForEach(Array(commands.enumerated()), id: \.offset) { _, command in
            switch command {
            case .newFolder: Button(command.title) { model.makeNewFolder() }
            case .paste: Button(command.title) { model.paste(move: false) }.disabled(Pasteboard.read().isEmpty)
            case .info: Button(command.title) { model.showFolderInfo() }
            case .undoTrash: Button(command.title) { model.undoTrash() }.disabled(!TrashHistory.shared.canUndo)
            case .openTrash: Button(command.title) { model.openTrash() }
            case .emptyTrash: Button(command.title) { Trash.empty() }
            case .sort: SortMenu(model: model)
            case .showHidden: Toggle(command.title, isOn: Binding(get: { model.showHidden }, set: { _ in model.toggleHidden() }))
            case .reload: Button(command.title) { model.reload() }
            case .copyPath: Button(command.title) { Pasteboard.writePaths([model.currentFolder]) }
            case .reveal: Button(command.title) { NSWorkspace.shared.activateFileViewerSelecting([model.currentFolder]) }
            case .divider: Divider()
            case .open, .openTab, .addSidebar, .quickLook, .trash, .rename, .compress, .duplicate, .copy: EmptyView()
            }
        }
    }
}

/// 並べ替えの項目（表示メニューとアイコン表示の右クリックで共用）
struct SortMenu: View {
    let model: BrowserModel

    var body: some View {
        Picker(localized("menu.sort"), selection: Binding(
            get: { model.sortKey }, set: { model.setSort(key: $0) }
        )) {
            ForEach(SortKey.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Picker(localized("menu.order"), selection: Binding(
            get: { model.ascending }, set: { model.setSort(ascending: $0) }
        )) {
            Text(localized("menu.ascending")).tag(true)
            Text(localized("menu.descending")).tag(false)
        }
    }
}

/// ドラッグするファイル。file URL に加えて、Finder と同じく旧形式のパス一覧も提供する
/// （file URL しか読まないアプリと、旧形式しか読まないアプリの両方に落とせる）
private final class FileDragWriter: NSObject, NSPasteboardWriting {
    private static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    let url: URL
    let allPaths: [String]?

    init(url: URL, allPaths: [String]?) {
        self.url = url
        self.allPaths = allPaths
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types = (url as NSURL).writableTypes(for: pasteboard)
        if allPaths != nil { types.append(Self.filenames) }
        return types
    }

    func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == Self.filenames ? [] : (url as NSURL).writingOptions(forType: type, pasteboard: pasteboard)
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == Self.filenames ? allPaths : (url as NSURL).pasteboardPropertyList(forType: type)
    }
}
