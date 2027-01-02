import AppKit
import SwiftUI
import XCTest
@testable import Lucenfolio

final class PaneTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let suite = UUID().uuidString
    private var child: URL { root.appendingPathComponent("child", isDirectory: true) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: root)
    }

    @MainActor private func makeWindow() -> WindowState {
        WindowState(defaults: UserDefaults(suiteName: suite)!, start: root)
    }

    @MainActor func testFullScreenFollowsOnlyTheHostWindow() async {
        _ = NSApplication.shared
        let first = NSWindow()
        let second = NSWindow()
        let state = makeWindow()
        state.hostWindow = first
        let center = NotificationCenter.default
        center.post(name: NSWindow.didEnterFullScreenNotification, object: second)
        XCTAssertFalse(state.isFullScreen)
        center.post(name: NSWindow.didEnterFullScreenNotification, object: first)
        XCTAssertTrue(state.isFullScreen)
        state.hostWindow = first
        XCTAssertTrue(state.isFullScreen)
        center.post(name: NSWindow.didExitFullScreenNotification, object: first)
        XCTAssertFalse(state.isFullScreen)

        state.hostWindow = second
        center.post(name: NSWindow.didEnterFullScreenNotification, object: first)
        XCTAssertFalse(state.isFullScreen)
    }

    @MainActor func testSplittingAndSwitchingTabsAreIndependent() async {
        let window = makeWindow()
        let left = window.activePane
        left.newTab(at: child)
        let original = left.selected
        window.setLayout(.vertical)
        let right = window.panes[1]
        XCTAssertEqual(left.tabs.count, 2)
        XCTAssertEqual(right.tabs.count, 1)
        XCTAssertEqual(right.selected.current, child)
        XCTAssertFalse(right.selected === original)
        right.newTab(at: root)
        XCTAssertTrue(window.activePane === right)
        let active = right.selected
        window.paneSplit = 320
        window.activateOtherPane()
        left.selectNext()
        XCTAssertEqual(window.activeModel.current, root)
        XCTAssertTrue(right.selected === active)
        XCTAssertEqual(window.paneSplit, 320)
        window.setLayout(.horizontal)
        XCTAssertTrue(window.panes[0] === left)
        XCTAssertTrue(window.panes[1] === right)
        XCTAssertTrue(right.selected === active)
        left.selectPrevious()
        XCTAssertTrue(window.activeModel === original)
    }

    @MainActor func testSharingSidebarAcrossBothSplitDirections() async throws {
        _ = NSApplication.shared
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let state = makeWindow()
        state.setLayout(.vertical)
        state.activateOtherPane()
        let active = state.activeModel
        let bounds = NSRect(x: 0, y: 0, width: 1040, height: 480)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: WindowPanes(window: state).defaultAppStorage(defaults))
        window.contentView = view

        func alpha(_ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
            window.layoutIfNeeded()
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / view.bounds.width
            return try XCTUnwrap(image.colorAt(x: Int(x * scale), y: Int(y * scale))).alphaComponent
        }

        // 左右分割では、右のサイドバーだった位置に操作対象の線が伸びる。
        await Task.yield()
        let sidebar = try alpha(4, 1)
        XCTAssertEqual(try alpha(650, 1), sidebar)
        defaults.set(true, forKey: SettingsKey.shareSidebar)
        await Task.yield()
        XCTAssertEqual(try alpha(650, 1), 1)
        XCTAssertTrue(state.activeModel === active)

        // 上下分割では、共有時だけ仕切りがサイドバーの手前で止まる。
        state.setLayout(.horizontal)
        await Task.yield()
        XCTAssertEqual(try alpha(4, 240), sidebar)
        XCTAssertEqual(try alpha(210, 245), 1)
        XCTAssertTrue(state.activeModel === active)
        defaults.set(false, forKey: SettingsKey.shareSidebar)
        await Task.yield()
        XCTAssertGreaterThan(try alpha(4, 240), sidebar)
        XCTAssertTrue(state.activeModel === active)
    }

    @MainActor func testUnsplitKeepsOnlySelectedTabOfLeftOrTopPane() async {
        for layout in [PaneLayout.vertical, .horizontal] {
            for activeIndex in 0...1 {
                let window = makeWindow()
                window.setLayout(layout)
                let first = window.panes[0]
                first.newTab(at: child)
                let selected = first.selected
                first.newTab(at: root)
                first.select(selected)
                window.panes[1].newTab(at: root)
                window.activate(window.panes[activeIndex])

                window.setLayout(.single)

                XCTAssertEqual(window.layout, .single)
                XCTAssertEqual(window.panes.count, 1)
                XCTAssertTrue(window.activePane === first)
                XCTAssertEqual(first.tabs.map(\.id), [selected.id])
                XCTAssertTrue(window.activeModel === selected)
                XCTAssertEqual(window.activeModel.current, child)
            }
        }
    }

    @MainActor func testSingleLayoutDoesNotCloseTabsWhenAlreadyUnsplit() async {
        let window = makeWindow()
        window.activePane.newTab(at: child)
        window.setLayout(.single)
        XCTAssertEqual(window.activePane.tabs.count, 2)
        XCTAssertEqual(window.activeModel.current, child)
    }

    @MainActor func testReorderUsesInsertionBoundaries() async {
        let window = makeWindow()
        let pane = window.activePane
        pane.newTab()
        pane.newTab()
        let original = pane.tabs.map(\.id)
        XCTAssertTrue(window.moveTab(original[0], to: pane, at: 3))
        XCTAssertEqual(pane.tabs.map(\.id), [original[1], original[2], original[0]])
        XCTAssertTrue(window.moveTab(original[0], to: pane, at: 0))
        XCTAssertTrue(window.moveTab(original[0], to: pane, at: 1))
        XCTAssertEqual(pane.tabs.map(\.id), original)
        XCTAssertEqual(pane.selected.id, original[0])
        XCTAssertFalse(window.moveTab(UUID(), to: pane, at: 0))
        XCTAssertFalse(window.moveTab(original[0], to: pane, at: 4))
        let otherWindow = makeWindow()
        XCTAssertFalse(window.moveTab(original[0], to: otherWindow.activePane, at: 0))
        XCTAssertEqual(pane.tabs.map(\.id), original)
    }

    @MainActor func testMoveKeepsStateAndRebindsNewTab() async {
        let window = makeWindow()
        window.setLayout(.vertical)
        let left = window.panes[0], right = window.panes[1]
        left.newTab(at: child)
        let tab = left.selected
        tab.go(to: root)
        tab.viewStyle = .icons
        tab.setSort(key: .size, ascending: false)
        tab.selection = [child]
        tab.scrollAnchor = child
        XCTAssertTrue(window.moveTab(tab.id, to: right, at: 0))
        XCTAssertEqual(left.tabs.count, 1)
        XCTAssertTrue(window.activePane === right)
        XCTAssertTrue(window.activeModel === tab)
        XCTAssertEqual(right.selected.selection, [child])
        XCTAssertEqual(right.selected.scrollAnchor, child)
        XCTAssertEqual(right.selected.viewStyle, .icons)
        XCTAssertEqual(right.selected.sortKey, .size)
        XCTAssertFalse(right.selected.ascending)
        tab.goBack()
        XCTAssertNil(tab.scrollAnchor)
        XCTAssertEqual(tab.current, child)
        tab.openInNewTab?(root)
        XCTAssertEqual(right.tabs.count, 3)
        XCTAssertEqual(left.tabs.count, 1)
        let last = left.selected
        XCTAssertTrue(window.moveTab(last.id, to: right, at: 3))
        XCTAssertEqual(window.layout, .single)
        XCTAssertTrue(window.activePane === right)
        XCTAssertTrue(window.activeModel === last)
        XCTAssertEqual(right.tabs.count, 4)
    }

    @MainActor func testClosingTabsDoesNotMergeOrCloseTheOtherPane() async {
        let window = makeWindow()
        window.setLayout(.vertical)
        let left = window.panes[0], right = window.panes[1]
        left.newTab()
        let selected = left.selected
        window.closeTab(left.tabs[0], in: left)
        XCTAssertTrue(window.activeModel === selected)
        XCTAssertEqual(window.panes.count, 2)
        right.newTab()
        window.closeTabInActivePane()
        XCTAssertEqual(right.tabs.count, 1)
        window.closeTabInActivePane()
        XCTAssertEqual(window.layout, .single)
        XCTAssertTrue(window.activePane === left)
        XCTAssertEqual(left.tabs.count, 1)
        XCTAssertTrue(window.activeModel === selected)
    }
}
