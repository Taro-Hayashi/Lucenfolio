import AppKit
import Observation

enum ViewStyle: String, Codable { case list, icons }

enum SortKey: String, Codable, CaseIterable {
    case name, modified, size, kind

    var title: String {
        switch self {
        case .name: localized("column.name")
        case .modified: localized("column.modified")
        case .size: localized("column.size")
        case .kind: localized("column.kind")
        }
    }
}

@MainActor
@Observable
final class BrowserModel: Identifiable {
    let id = UUID()
    private(set) var current: URL {
        didSet { scrollAnchor = nil }
    }
    /// タブを切り替えたときに先頭に戻す項目。スクロール中はビュー全体を更新しない。
    @ObservationIgnored var scrollAnchor: FileItem.ID?
    /// 一覧が元のスクロール位置より短くなるたびに増え、ビューを作り直して scrollAnchor の位置から表示させる
    private(set) var listGeneration = 0
    private(set) var items: [FileItem] = [] {
        didSet { rowIndex = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.id, $0) }) }
    }
    /// 縞模様用の行番号
    private(set) var rowIndex: [FileItem.ID: Int] = [:]
    /// リスト表示で展開しているフォルダ。items にはその中身が親の直後に続く
    private(set) var expanded = Set<URL>()
    /// 各項目の階層（展開したフォルダの中身は 1 以上）
    private(set) var depth: [FileItem.ID: Int] = [:]
    var selection = Set<FileItem.ID>()
    private(set) var sortKey = SortKey.name
    private(set) var ascending = true
    /// Shift+クリックの範囲選択の起点
    private var anchor: FileItem.ID?
    var viewStyle = ViewStyle.list {
        // アイコン表示には階層がないので、展開を畳んでから切り替える
        didSet {
            if viewStyle == .icons, !expanded.isEmpty { expanded.removeAll(); reload() }
            saveDisplay()
        }
    }
    var showHidden = false {
        didSet { saveDisplay() }
    }
    /// アイコン表示の 1 行に並ぶ数（↑↓で上下の行へ移るため、ビューが設定する）
    @ObservationIgnored var gridColumns = 1
    /// キー操作で選択した項目。見える位置までスクロールする
    private(set) var revealed: FileItem.ID?
    /// 選択解除後に同じ項目を選び直したときも、一覧にスクロールを要求する。
    private(set) var revealRequest = 0
    /// 読み込むたびに増える（空き容量の読み直しの合図）
    private(set) var revision = 0
    var errorMessage: String?
    var pendingDeletion: FileOperations.PendingDeletion?
    var accessDeniedFolder: URL?
    var renaming: URL?
    /// 名前変更中のテキスト欄の内容（確定は finishRename）
    var renameText = ""
    /// リスト表示の列の並び・幅・表示（変更は保存する）
    var columns = ColumnLayout.load() {
        didSet { if columns != oldValue { columns.save() } }
    }
    /// 行のクリックでキー操作のフォーカスを本体へ戻すための合図（増えるたびにビューが反応する）
    private(set) var focusRequest = 0
    /// フォルダを新規タブで開く（所属するペインが設定する）
    var openInNewTab: ((URL) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    private var back: [URL] = []
    private var forward: [URL] = []
    @ObservationIgnored private var watchers: [URL: DispatchSourceFileSystemObject] = [:]
    @ObservationIgnored private var pendingReload: Task<Void, Never>?
    @ObservationIgnored private var settingsObserver: NSObjectProtocol?

    /// display を省くと、最後に選んだ表示方法で始める
    init(start: URL = FileManager.default.homeDirectoryForCurrentUser, display: DisplayOptions? = nil,
         defaults: UserDefaults = .standard) {
        self.defaults = defaults
        current = start
        let display = display ?? DisplayOptions.load(from: defaults)
        viewStyle = display.viewStyle
        sortKey = display.sortKey
        ascending = display.ascending
        showHidden = display.showHidden
        savesDisplay = true
        reload()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.foldersFirst != Self.foldersFirstSetting else { return }
                self.foldersFirst = Self.foldersFirstSetting
                if self.sortKey == .name { self.reload() }
            }
        }
    }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        pendingReload?.cancel()
        for source in watchers.values { source.cancel() }
    }

    var display: DisplayOptions {
        DisplayOptions(viewStyle: viewStyle, sortKey: sortKey, ascending: ascending, showHidden: showHidden)
    }
    /// 保存した値を初期化で入れる間は、書き戻さない
    @ObservationIgnored private var savesDisplay = false
    private func saveDisplay() { if savesDisplay { display.save(to: defaults) } }

    /// 名前順のときフォルダを先頭にまとめるか（設定を写した値）
    private var foldersFirst = BrowserModel.foldersFirstSetting
    private static var foldersFirstSetting: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.foldersFirst) as? Bool ?? true
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    var title: String { isVirtual ? ICloudDrive.title : FileManager.default.displayName(atPath: current.path) }
    /// 表示中が iCloud Drive の仮想フォルダ
    var isVirtual: Bool { ICloudDrive.isRoot(current) }
    /// ファイル操作（ペースト、新規フォルダ、ドロップ）の対象になる実体のフォルダ
    var currentFolder: URL { isVirtual ? ICloudDrive.cloudDocs : current }
    /// フォルダ直下の項目数（展開したフォルダの中身は数えない）
    var itemCount: Int { items.count { depth[$0.id] == 0 } }
    var selectedURLs: [URL] { items.filter { selection.contains($0.id) }.map(\.url) }

    func go(to url: URL) {
        // フォルダへのシンボリックリンクは Finder と同じく指す先へ移る（リンクのままでは中身を読めない）
        var url = url
        if url.isFileURL, (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
            url = url.resolvingSymlinksInPath()
        }
        guard url.standardizedFileURL != current.standardizedFileURL else { return }
        back.append(current)
        forward.removeAll()
        current = url
        selection.removeAll()
        expanded.removeAll()
        reload()
    }

    func goBack() {
        guard let url = back.popLast() else { return }
        forward.append(current)
        current = url
        selection.removeAll()
        expanded.removeAll()
        reload()
    }

    func goForward() {
        guard let url = forward.popLast() else { return }
        back.append(current)
        current = url
        selection.removeAll()
        expanded.removeAll()
        reload()
    }

    // MARK: リスト表示での展開

    func isExpanded(_ item: FileItem) -> Bool { expanded.contains(item.url) }

    /// フォルダの中身をその行の下に展開する／畳む。畳むときは中の選択も外す
    func toggleExpand(_ item: FileItem) {
        guard item.isBrowsable else { return }
        if expanded.contains(item.url) {
            let prefix = item.url.standardizedFileURL.path + "/"
            expanded = expanded.filter { !$0.standardizedFileURL.path.hasPrefix(prefix) && $0 != item.url }
            selection = selection.filter { !$0.standardizedFileURL.path.hasPrefix(prefix) }
        } else {
            expanded.insert(item.url)
        }
        reload()
    }

    func goUp() {
        guard !isVirtual else { return }
        // iCloud Drive の直下に見せているフォルダからは仮想フォルダへ戻る
        if ICloudDrive.isTopLevel(current) { go(to: ICloudDrive.root); return }
        let parent = current.deletingLastPathComponent()
        if parent.path != current.path { go(to: parent) }
    }

    func open(_ item: FileItem) {
        if item.isBrowsable { go(to: item.url) } else { NSWorkspace.shared.open(item.url) }
    }

    /// 選択項目を開く。複数のときは Finder と同じく、フォルダは新規タブで、ファイルは既定のアプリごとにまとめて一度に渡す
    /// （プレビューなどは複数のファイルを 1 つのウインドウで開く）
    func openSelection() {
        let selected = items.filter { selection.contains($0.id) }
        if selected.count == 1 { open(selected[0]); return }
        for item in selected where item.isBrowsable {
            if let openInNewTab { openInNewTab(item.url) } else { go(to: item.url) }
        }
        let files = selected.filter { !$0.isBrowsable }.map(\.url)
        let workspace = NSWorkspace.shared
        let groups = Dictionary(grouping: files) { workspace.urlForApplication(toOpen: $0) }
        for (app, urls) in groups {
            if let app {
                workspace.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            } else {
                urls.forEach { workspace.open($0) }
            }
        }
    }

    /// 同じ列なら昇順・降順を切り替え、違う列なら昇順で並べ替える
    func sort(by key: SortKey) {
        if sortKey == key { ascending.toggle() } else { sortKey = key; ascending = true }
        saveDisplay()
        reload()
    }

    /// メニューからの指定（切り替えではなく、指定した並びにする）
    func setSort(key: SortKey? = nil, ascending: Bool? = nil) {
        sortKey = key ?? sortKey
        self.ascending = ascending ?? self.ascending
        saveDisplay()
        reload()
    }

    /// フォルダの中身を並べ替えて返す。展開中のフォルダは、その直後に中身を階層を 1 つ深くして続ける
    private func load(_ folder: URL, depth level: Int, into list: inout [FileItem], depths: inout [FileItem.ID: Int]) throws {
        watch(ICloudDrive.isRoot(folder) ? ICloudDrive.cloudDocs : folder)
        let entries: [FileItem]
        if ICloudDrive.isRoot(folder) {
            entries = try ICloudDrive.contents(showHidden: showHidden)
        } else {
            var options: FileManager.DirectoryEnumerationOptions = []
            if !showHidden { options.insert(.skipsHiddenFiles) }
            // フォルダへのシンボリックリンクはファイルの URL として来るので、フォルダの URL に直してから読む
            entries = try FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: folder.path, isDirectory: true),
                includingPropertiesForKeys: FileItem.keys, options: options).map { FileItem(url: $0) }
        }
        for item in sorted(entries) {
            list.append(item)
            depths[item.id] = level
            if item.isBrowsable, expanded.contains(item.url) {
                do {
                    try load(item.url, depth: level + 1, into: &list, depths: &depths)
                } catch {
                    expanded.remove(item.url)
                    if Self.isAccessDenied(error) { accessDeniedFolder = item.url }
                }
            }
        }
    }

    /// 並べ替え。種類・変更日・サイズが同じ項目は、昇順降順にかかわらず名前順にする。
    /// 名前順では設定によりフォルダ（パッケージを除く）を昇順降順にかかわらず先頭にまとめる
    private func sorted(_ list: [FileItem]) -> [FileItem] {
        list.sorted { a, b in
            if sortKey == .name, foldersFirst, a.isBrowsable != b.isBrowsable { return a.isBrowsable }
            let order: ComparisonResult = switch sortKey {
            case .name: a.name.localizedStandardCompare(b.name)
            case .modified: a.modified < b.modified ? .orderedAscending : a.modified > b.modified ? .orderedDescending : .orderedSame
            case .size: a.size < b.size ? .orderedAscending : a.size > b.size ? .orderedDescending : .orderedSame
            case .kind: a.kind.localizedStandardCompare(b.kind)
            }
            if order == .orderedSame {
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return order == (ascending ? .orderedAscending : .orderedDescending)
        }
    }

    /// 一覧にある項目だけを選択し、見える位置までスクロールする
    func reveal(_ urls: [URL]) {
        let visible = items.map(\.id).filter(Set(urls).contains)
        guard let first = visible.first else { return }
        selection = Set(visible)
        anchor = first
        revealed = first
        revealRequest &+= 1
    }

    /// 選択項目を消す操作を行い、選択がすべてなくなったら次に残る項目を選ぶ（末尾を消したときは手前の項目）
    func selectNextAfterDeleting(_ delete: () -> Void) {
        let before = items
        let last = before.lastIndex { selection.contains($0.id) }
        delete()
        guard let last, selection.isEmpty,
              defaults.object(forKey: SettingsKey.selectNextAfterDelete) as? Bool ?? true else { return }
        let remains = { (item: FileItem) in self.rowIndex[item.id] != nil }
        if let next = before[last...].first(where: remains) ?? before[..<last].last(where: remains) {
            reveal([next.url])
        }
    }

    func requestFocus() { focusRequest &+= 1 }

    /// クリックでの選択（⌘で追加・解除、⇧で範囲）
    func click(_ item: FileItem, flags: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        if flags.contains(.command) {
            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
            anchor = item.id
        } else if flags.contains(.shift), let anchor, let from = rowIndex[anchor], let to = rowIndex[item.id] {
            selection = Set(items[min(from, to)...max(from, to)].map(\.id))
        } else {
            selection = [item.id]
            anchor = item.id
        }
        if renaming != nil, renaming != item.id { finishRename() }
    }

    enum Direction { case up, down, left, right }

    /// 矢印キーで選択を動かす。アイコン表示の↑↓は上下の行へ、それ以外は前後の項目へ移る
    func moveSelection(_ direction: Direction) {
        let row = viewStyle == .icons ? max(gridColumns, 1) : 1
        switch direction {
        case .up: moveSelection(by: -row)
        case .down: moveSelection(by: row)
        case .left: moveSelection(by: -1)
        case .right: moveSelection(by: 1)
        }
    }

    /// 選択を offset だけ前後に動かす
    func moveSelection(by offset: Int) {
        guard !items.isEmpty else { return }
        let current = selection.compactMap { rowIndex[$0] }
        // 未選択なら、行の幅にかかわらず先頭か末尾から始める
        let target = if offset > 0 { current.max().map { $0 + offset } ?? 0 } else { current.min().map { $0 + offset } ?? items.count - 1 }
        let next = min(max(target, 0), items.count - 1)
        selection = [items[next].id]
        anchor = items[next].id
        revealed = items[next].id
        revealRequest &+= 1
    }

    private static func isAccessDenied(_ error: Error) -> Bool {
        switch error {
        case CocoaError.fileReadNoPermission, POSIXError.EACCES, POSIXError.EPERM: true
        default: false
        }
    }

    func reload() {
        pendingReload?.cancel()
        pendingReload = nil
        revision &+= 1
        do {
            var list: [FileItem] = []
            var depths: [FileItem.ID: Int] = [:]
            try load(current, depth: 0, into: &list, depths: &depths)
            depth = depths
            keepScrollAnchor(in: list)
            items = list
            selection = selection.filter { id in items.contains { $0.id == id } }
        } catch {
            items = []
            if Self.isAccessDenied(error) {
                accessDeniedFolder = currentFolder
            } else {
                errorMessage = error.localizedDescription
            }
        }
        for folder in watchers.keys where folder != currentFolder && (!expanded.contains(folder) || rowIndex[folder] == nil) {
            watchers.removeValue(forKey: folder)?.cancel()
        }
    }

    /// フォルダを畳むなどして一覧が元のスクロール位置より短くなると、何もない場所が表示されて真っ白になる。
    /// 先頭に見えていた項目か、その上で残る最も近い項目へ合わせ直す
    private func keepScrollAnchor(in list: [FileItem]) {
        guard let scrollAnchor, let row = rowIndex[scrollAnchor], row >= list.count else { return }
        let ids = Set(list.map(\.id))
        self.scrollAnchor = items[...row].last { ids.contains($0.id) }?.id ?? list.first?.id
        listGeneration &+= 1
    }

    /// 列挙中に完了したダウンロードも検知できるよう、読み込みの前に監視を始め、再読み込み中も維持する。
    private func watch(_ folder: URL) {
        guard watchers[folder] == nil else { return }
        let fd = Darwin.open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete, .revoke], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let watcher = self.watchers[folder] else { return }
                if !watcher.data.intersection([.rename, .delete, .revoke]).isEmpty {
                    self.watchers.removeValue(forKey: folder)?.cancel()
                }
                self.scheduleReload()
            }
        }
        source.setCancelHandler { close(fd) }
        watchers[folder] = source
        source.resume()
    }

    /// 一時ファイルの作成・名前変更・削除など、短時間に続く通知をまとめる。
    private func scheduleReload() {
        guard pendingReload == nil else { return }
        pendingReload = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            self?.reload()
        }
    }
}
