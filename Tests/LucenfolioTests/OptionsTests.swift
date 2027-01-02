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

}
