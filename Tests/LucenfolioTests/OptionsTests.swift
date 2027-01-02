import AppKit
import XCTest
@testable import Lucenfolio

final class OptionsTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let suite = UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private var child: URL { root.appendingPathComponent("child", isDirectory: true) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        for name in ["a.txt", "b.tar.gz", "c", ".hidden"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: root)
    }

    private func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent) }

    // MARK: 名前変更

    func testRenameSelectsNameWithoutExtension() throws {
        let folder = root.appendingPathComponent("folder.v2", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func stem(_ url: URL) -> String {
            (url.lastPathComponent as NSString).substring(with: FileItem(url: url).stemRange)
        }
        XCTAssertEqual(stem(root.appendingPathComponent("a.txt")), "a")
        XCTAssertEqual(stem(root.appendingPathComponent("b.tar.gz")), "b.tar")
        XCTAssertEqual(stem(root.appendingPathComponent("c")), "c")
        XCTAssertEqual(stem(root.appendingPathComponent(".hidden")), ".hidden")
        XCTAssertEqual(stem(folder), "folder.v2")
        XCTAssertEqual(stem(root.appendingPathComponent("写真👍.png")), "写真👍")
    }

    // MARK: 矢印キー

    @MainActor func testArrowsMoveByRowInIconView() async throws {
        let folder = root.appendingPathComponent("grid", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<7 { try Data().write(to: folder.appendingPathComponent("\(index)")) }
        let model = BrowserModel(start: folder, defaults: defaults)
        func selected() -> [String] { names(model.selectedURLs) }

        model.moveSelection(.right)
        XCTAssertEqual(selected(), ["0"])
        model.moveSelection(.down)
        XCTAssertEqual(selected(), ["1"])
        model.viewStyle = .icons
        model.gridColumns = 3
        model.moveSelection(.down)
        XCTAssertEqual(selected(), ["4"])
        model.moveSelection(.left)
        XCTAssertEqual(selected(), ["3"])
        model.moveSelection(.up)
        XCTAssertEqual(selected(), ["0"])
        model.moveSelection(.up)
        XCTAssertEqual(selected(), ["0"])
        model.selection = []
        model.moveSelection(.down)
        XCTAssertEqual(selected(), ["0"])
        XCTAssertEqual(model.revealed?.lastPathComponent, "0")

        XCTAssertEqual(FileIconView.columnCount(in: 24 + 96 * 3 + 12 * 2), 3)
        XCTAssertEqual(FileIconView.columnCount(in: 24 + 96 * 3 + 12 * 2 - 1), 2)
        XCTAssertEqual(FileIconView.columnCount(in: 10), 1)
    }

    // MARK: 削除後の選択

    /// 本物のゴミ箱を使わないように、ゴミ箱非対応の項目として確認後に削除する経路で確かめる
    @MainActor private func delete(_ names: [String], in model: BrowserModel) throws {
        model.selection = Set(model.items.filter { names.contains($0.name) }.map(\.id))
        XCTAssertEqual(model.selection.count, names.count)
        let request = try XCTUnwrap(FileOperations.trash(model.selectedURLs) { _ in throw CocoaError(.featureUnsupported) })
        model.pendingDeletion = request
        model.confirmDeletion(request)
        XCTAssertNil(model.errorMessage)
    }

    @MainActor func testDeletingSelectsTheNextItem() async throws {
        let folder = root.appendingPathComponent("delete", isDirectory: true)
        let sub = folder.appendingPathComponent("0", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data().write(to: sub.appendingPathComponent("inner.txt"))
        for index in 1...7 { try Data().write(to: folder.appendingPathComponent("\(index).txt")) }
        let model = BrowserModel(start: folder, defaults: defaults)

        try delete(["2.txt"], in: model)
        XCTAssertEqual(names(model.selectedURLs), ["3.txt"])
        XCTAssertEqual(model.revealed?.lastPathComponent, "3.txt")
        // 直前と同じ項目でも、見える位置までスクロールする
        let request = model.revealRequest
        model.reveal(model.selectedURLs)
        XCTAssertEqual(model.revealRequest, request + 1)
        // 離れた複数の項目は、最後の項目の次
        try delete(["1.txt", "4.txt"], in: model)
        XCTAssertEqual(names(model.selectedURLs), ["5.txt"])
        // 展開したフォルダは、一緒に消える中身を飛ばす
        model.toggleExpand(model.items[0])
        XCTAssertEqual(model.items[1].name, "inner.txt")
        try delete(["0"], in: model)
        XCTAssertEqual(names(model.selectedURLs), ["3.txt"])
        // 末尾は手前の項目
        try delete(["7.txt"], in: model)
        XCTAssertEqual(names(model.selectedURLs), ["6.txt"])

        defaults.set(false, forKey: SettingsKey.selectNextAfterDelete)
        try delete(["3.txt"], in: model)
        XCTAssertEqual(model.selection, [])
        defaults.removeObject(forKey: SettingsKey.selectNextAfterDelete)
        try delete(["5.txt", "6.txt"], in: model)
        XCTAssertEqual(model.items.count, 0)
        XCTAssertEqual(model.selection, [])
    }

    // MARK: ステータスバー

    @MainActor func testStatusCountsOnlyTheFolderItself() async throws {
        try Data().write(to: child.appendingPathComponent("inner"))
        let model = BrowserModel(start: root, defaults: defaults)
        XCTAssertEqual(model.itemCount, 4)
        model.toggleExpand(try XCTUnwrap(model.items.first { $0.isBrowsable }))
        XCTAssertEqual(model.items.count, 5)
        XCTAssertEqual(model.itemCount, 4)
        let revision = model.revision
        model.toggleHidden()
        XCTAssertEqual(model.itemCount, 5)
        XCTAssertGreaterThan(model.revision, revision)
    }

    func testVolumeCapacity() throws {
        let capacity = try XCTUnwrap(VolumeCapacity(path: root.path))
        XCTAssertGreaterThan(capacity.total, 0)
        XCTAssertTrue((1...capacity.total).contains(capacity.available))
        XCTAssertNil(VolumeCapacity(path: root.appendingPathComponent("missing").path))
    }

    // MARK: 右クリックメニュー

    @MainActor func testContextMenuEditsAreSaved() async {
        let store = ContextMenuStore(defaults: defaults)
        XCTAssertEqual(store.commands(.selection), MenuScope.selection.defaults)
        XCTAssertEqual(store.unused(.background), [.showHidden, .reload, .copyPath, .reveal,
                                                     .undoTrash, .openTrash, .emptyTrash])

        for entry in store.entries(.background).dropFirst(2) { store.remove(entry.id, from: .background) }
        XCTAssertEqual(store.commands(.background), [.newFolder, .paste])
        store.add(.reload, to: .background, after: store.entries(.background)[0].id)
        store.add(.divider, to: .background)
        XCTAssertEqual(store.commands(.background), [.newFolder, .reload, .paste, .divider])
        store.move(from: [0], to: 3, in: .background)
        XCTAssertEqual(store.commands(.background), [.reload, .paste, .newFolder, .divider])
        store.move(from: [2], to: 0, in: .background)
        XCTAssertEqual(store.commands(.background), [.newFolder, .reload, .paste, .divider])

        let reopened = ContextMenuStore(defaults: defaults)
        XCTAssertEqual(reopened.commands(.background), [.newFolder, .reload, .paste, .divider])
        XCTAssertEqual(reopened.commands(.selection), MenuScope.selection.defaults)
        reopened.reset(.background)
        XCTAssertEqual(ContextMenuStore(defaults: defaults).commands(.background), MenuScope.background.defaults)

        // 新しい版で保存した知らない項目は読み飛ばす
        defaults.set(["open", "future", "sort"], forKey: SettingsKey.selectionMenu)
        XCTAssertEqual(ContextMenuStore(defaults: defaults).commands(.selection), [.open])
    }

    func testRedundantDividersAreTrimmed() {
        XCTAssertEqual(MenuCommand.trimmed([.divider, .open, .divider, .divider, .copy, .divider]), [.open, .divider, .copy])
        XCTAssertEqual(MenuCommand.trimmed([.divider, .divider]), [])
        for scope in MenuScope.allCases {
            XCTAssertEqual(MenuCommand.trimmed(scope.defaults), scope.defaults)
            XCTAssertTrue(Set(scope.defaults).subtracting([.divider]).isSubset(of: scope.available))
        }
    }

    // MARK: 状態の記憶

    @MainActor func testNewTabsUseTheLastDisplayOptions() async {
        let model = BrowserModel(start: root, defaults: defaults)
        XCTAssertEqual(model.display, DisplayOptions())
        model.toggleHidden()
        model.viewStyle = .icons
        model.setSort(key: .size, ascending: false)
        let next = BrowserModel(start: root, defaults: defaults)
        XCTAssertEqual(next.display, DisplayOptions(viewStyle: .icons, sortKey: .size, ascending: false, showHidden: true))
        XCTAssertTrue(next.items.contains { $0.name == ".hidden" })
        // 復元したタブの表示方法は、次のタブの初期値を変えない
        let restored = BrowserModel(start: root, display: DisplayOptions(), defaults: defaults)
        XCTAssertEqual(restored.display, DisplayOptions())
        XCTAssertEqual(DisplayOptions.load(from: defaults), next.display)
    }

    @MainActor func testSessionIsRestoredByTheFirstWindowOnly() async throws {
        _ = NSApplication.shared
        let host = NSWindow()
        host.isReleasedWhenClosed = false
        let center = NotificationCenter.default
        let state = WindowState(defaults: defaults, start: root)
        state.hostWindow = host
        center.post(name: NSWindow.didBecomeKeyNotification, object: host)
        state.setLayout(.vertical)
        state.panes[0].newTab(at: child)
        state.panes[1].selected.go(to: child)
        state.panes[1].selected.toggleHidden()
        state.activate(state.panes[1])
        state.paneSplit = 321
        try await Task.sleep(for: .milliseconds(50))

        // 開いているウインドウがある間の追加のウインドウは引き継がない
        XCTAssertEqual(WindowState(defaults: defaults, start: root).activeModel.current, root)

        center.post(name: NSWindow.willCloseNotification, object: host)
        let restored = WindowState(defaults: defaults, start: root)
        XCTAssertEqual(restored.layout, .vertical)
        XCTAssertEqual(restored.paneSplit, 321)
        XCTAssertTrue(restored.activePane === restored.panes[1])
        XCTAssertEqual(names(restored.panes[0].tabs.map(\.current)), names([root, child]))
        XCTAssertEqual(restored.panes[0].selectedIndex, 1)
        XCTAssertEqual(restored.activeModel.current.path, child.path)
        XCTAssertTrue(restored.activeModel.showHidden)
        XCTAssertFalse(restored.panes[0].selected.showHidden)

        // なくなったフォルダは開始フォルダで開く
        try FileManager.default.removeItem(at: child)
        let fallback = WindowState(defaults: defaults, start: root)
        XCTAssertEqual(fallback.activeModel.current, root)
        XCTAssertNil(fallback.activeModel.errorMessage)

        defaults.set(false, forKey: SettingsKey.restoreSession)
        XCTAssertEqual(WindowState(defaults: defaults, start: root).panes[0].tabs.count, 1)
        defaults.set(true, forKey: SettingsKey.restoreSession)
        defaults.set(Data("broken".utf8), forKey: SettingsKey.session)
        XCTAssertEqual(WindowState(defaults: defaults, start: root).panes[0].tabs.count, 1)
    }

    // MARK: 共有

    @MainActor func testNetworkServerAddresses() async throws {
        let nas = try XCTUnwrap(NetworkServer(service: "NAS-1"))
        XCTAssertEqual(nas.address, "smb://NAS-1._smb._tcp.local")
        for name in ["Office Printer", "書斎のNAS", "a.b/c@d:e"] {
            let server = try XCTUnwrap(NetworkServer(service: name))
            XCTAssertEqual(server.name, name)
            XCTAssertNotNil(URL(string: server.address)?.host, name)
            XCTAssertFalse(ServerConnection.normalized(server.address).isEmpty, name)
        }

        func owns(_ server: NetworkServer, _ url: String) -> Bool { server.owns(URL(string: url)!) }
        for host in ["NAS-1.local.:445", "user@nas-1._smb._tcp.local", "nas-1"] {
            XCTAssertTrue(owns(nas, "smb://\(host)/data"), host)
        }
        XCTAssertFalse(owns(nas, "smb://nas-b.local/data"))
        let share = try XCTUnwrap(NetworkServer(saved: "smb://192.168.1.5/data"))
        XCTAssertEqual(share.name, "192.168.1.5/data")
        XCTAssertTrue(owns(share, "smb://192.168.1.5/Data"))
        XCTAssertFalse(owns(share, "smb://192.168.1.5/other"))
        XCTAssertFalse(owns(share, "smb://192.168.1.6/data"))

        let saved = ["smb://nas-1.local", "smb://nas-1.local/data"].compactMap(NetworkServer.init(saved:))
        XCTAssertEqual(NetworkServer.merged(discovered: [nas], saved: saved), [nas, saved[1]])
    }

    // MARK: サイドバーの並び

    func testSidebarSectionOrder() {
        XCTAssertEqual(SidebarSection.ordered([]), [.favorites, .volumes, .network])
        XCTAssertEqual(SidebarSection.ordered(["network", "future", "network"]), [.network, .favorites, .volumes])

        let heights: [CGFloat] = [100, 40, 60]
        func destination(_ from: Int, _ offset: CGFloat) -> Int {
            SidebarSection.destination(from: from, offset: offset, heights: heights)
        }
        XCTAssertEqual(destination(0, 20), 0)
        XCTAssertEqual(destination(0, 21), 1)
        XCTAssertEqual(destination(0, 70), 1)
        XCTAssertEqual(destination(0, 71), 2)
        XCTAssertEqual(destination(0, 999), 2)
        XCTAssertEqual(destination(0, -999), 0)
        XCTAssertEqual(destination(2, -21), 1)
        XCTAssertEqual(destination(2, -91), 0)
    }

    func testServerOrderKeepsUnknownServersLast() {
        let servers = ["a", "b", "c", "d"].compactMap(NetworkServer.init(service:))
        let order = [servers[2].address: 0, servers[0].address: 1, "smb://offline": 2]
        XCTAssertEqual(NetworkServer.sorted(servers, by: order).map(\.name), ["c", "a", "b", "d"])
    }

    // MARK: ゴミ箱

    /// 実際のゴミ箱の代わりに、フォルダへ移して記録する
    @MainActor private func discard(_ names: [String], into trash: URL, history: TrashHistory) throws {
        history.record(try names.map { name in
            let original = root.appendingPathComponent(name), trashed = trash.appendingPathComponent(name)
            try FileManager.default.moveItem(at: original, to: trashed)
            return .init(original: original, trashed: trashed)
        })
    }

    private func text(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    @MainActor func testUndoTrashRestoresLatestBatchFirst() async throws {
        let trash = root.appendingPathComponent("trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let history = TrashHistory()
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.undo().restored.isEmpty)
        try discard(["a.txt", "c"], into: trash, history: history)
        try discard(["child"], into: trash, history: history)

        let first = history.undo()
        XCTAssertNil(first.error)
        XCTAssertEqual(names(first.restored), ["child"])
        XCTAssertTrue(first.restored[0].hasDirectoryPath)
        // 同じ名前があれば上書きせず、番号を付けて戻す
        try Data("newer".utf8).write(to: root.appendingPathComponent("a.txt"))
        let second = history.undo()
        XCTAssertNil(second.error)
        XCTAssertEqual(names(second.restored), ["a 2.txt", "c"])
        XCTAssertEqual(try text("a.txt"), "newer")
        XCTAssertEqual(try text("a 2.txt"), "x")
        XCTAssertFalse(history.canUndo)
    }

    @MainActor func testUndoTrashFailuresKeepWhatCanStillBeRestored() async throws {
        let fm = FileManager.default
        let trash = root.appendingPathComponent("trash", isDirectory: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let history = TrashHistory()
        let inner = child.appendingPathComponent("inner"), trashedInner = trash.appendingPathComponent("inner")
        try Data("inner".utf8).write(to: trashedInner)
        history.record([.init(original: inner, trashed: trashedInner)])
        try fm.removeItem(at: child)
        XCTAssertNotNil(history.undo().error)
        XCTAssertTrue(history.canUndo)
        try fm.createDirectory(at: child, withIntermediateDirectories: true)
        XCTAssertNil(history.undo().error)
        XCTAssertEqual(try String(contentsOf: inner, encoding: .utf8), "inner")

        // 空にした後に同じ名前で入った別の項目は戻さない
        try discard(["a.txt"], into: trash, history: history)
        try fm.moveItem(at: trash.appendingPathComponent("a.txt"), to: root.appendingPathComponent("moved"))
        try Data("other".utf8).write(to: trash.appendingPathComponent("a.txt"))
        let result = history.undo()
        XCTAssertNotNil(result.error)
        XCTAssertTrue(result.restored.isEmpty)
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("a.txt").path))
    }

    @MainActor func testEmptyingDeletesOnlyTrashContents() async throws {
        let fm = FileManager.default
        let trash = root.appendingPathComponent("trash", isDirectory: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        try Data().write(to: trash.appendingPathComponent(".DS_Store"))
        let history = TrashHistory()
        try discard(["a.txt", ".hidden"], into: trash, history: history)
        try fm.createSymbolicLink(at: trash.appendingPathComponent("link"), withDestinationURL: child)
        try Data().write(to: child.appendingPathComponent("keep"))
        let linked = root.appendingPathComponent("linked", isDirectory: false)
        try fm.createSymbolicLink(at: linked, withDestinationURL: child)

        let items = Trash.contents(of: [trash, linked, root.appendingPathComponent("missing")])
        XCTAssertEqual(Set(names(items)), ["a.txt", ".hidden", "link"])
        let result = Trash.delete(items + [trash.appendingPathComponent("vanished")])
        XCTAssertNotNil(result.error)
        XCTAssertEqual(result.deleted.count, 3)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: trash.path), [".DS_Store"])
        XCTAssertTrue(fm.fileExists(atPath: child.appendingPathComponent("keep").path))
        history.prune()
        XCTAssertFalse(history.canUndo)
    }
}
