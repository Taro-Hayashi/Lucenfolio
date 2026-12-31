import SwiftUI
import XCTest
@testable import Lucenfolio

final class TabBarViewTests: XCTestCase {
    @MainActor func testHoverOnlyChangesTheRoundedInterior() throws {
        func render(selected: Bool, hovering: Bool, addButton: Bool = false) throws -> NSBitmapImageRep {
            let view = TabBackground(isSelected: selected, hovering: hovering, circular: addButton)
                .frame(width: addButton ? 28 : 96, height: 28)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        let normal = try render(selected: false, hovering: false)
        let hovered = try render(selected: false, hovering: true)
        let selected = try render(selected: true, hovering: false)
        // 外周・角は通常時と同色。内側だけが明るくなり、選択時は透明になる。
        for (x, y) in [(4, 28), (186, 28), (96, 2), (96, 52), (9, 7), (182, 48)] {
            XCTAssertEqual(hovered.colorAt(x: x, y: y), normal.colorAt(x: x, y: y))
            XCTAssertEqual(hovered.colorAt(x: x, y: y), selected.colorAt(x: x, y: y))
        }
        let highlight = try XCTUnwrap(hovered.colorAt(x: 96, y: 28)).alphaComponent
        XCTAssertGreaterThan(highlight, 0)
        XCTAssertLessThan(highlight, try XCTUnwrap(normal.colorAt(x: 96, y: 28)).alphaComponent)
        XCTAssertEqual(selected.colorAt(x: 96, y: 28)?.alphaComponent, 0)
        // 「＋」は直径22ptの正円。上下左右の端と斜め方向の内外を2倍解像度で確認する。
        let addButton = try render(selected: false, hovering: true, addButton: true)
        for (x, y) in [(28, 28), (7, 28), (48, 28), (28, 7), (28, 48), (14, 14)] {
            XCTAssertEqual(addButton.colorAt(x: x, y: y), hovered.colorAt(x: 96, y: 28))
        }
        for (x, y) in [(4, 28), (51, 28), (28, 4), (28, 51), (11, 11), (44, 44)] {
            XCTAssertEqual(addButton.colorAt(x: x, y: y), normal.colorAt(x: 96, y: 28))
        }
    }

    @MainActor func testSplitPaneIndicatorLeavesFullTopMargin() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: SettingsKey.alwaysShowTabBar)
        let state = WindowState(defaults: defaults, start: Bundle.main.bundleURL)
        state.setLayout(.vertical)
        let bounds = NSRect(x: 0, y: 0, width: 640, height: 240)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: PaneView(pane: state.activePane, window: state)
            .defaultAppStorage(defaults))
        window.contentView = view
        window.layoutIfNeeded()
        await Task.yield()
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        let scale = CGFloat(image.pixelsWide) / view.bounds.width
        func alpha(_ y: CGFloat) throws -> CGFloat {
            try XCTUnwrap(image.colorAt(x: Int(230 * scale), y: Int(y * scale))).alphaComponent
        }
        // 上から操作対象の線2pt、余白3pt、タブ内側の順。
        XCTAssertEqual(try alpha(1), 1)
        for y in 2...4 {
            XCTAssertEqual(try alpha(CGFloat(y)), 0.12, accuracy: 0.01)
        }
        XCTAssertEqual(try alpha(5), 0)
    }

    @MainActor func testVisibilityFollowsEachPaneAndSharedPreference() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = WindowState(defaults: defaults, start: Bundle.main.bundleURL)
        state.setLayout(.vertical)
        let bars = state.panes.map { pane in
            NSHostingView(rootView: TabBarView(pane: pane, window: state)
                .frame(width: 320).defaultAppStorage(defaults))
        }
        func heights() -> [CGFloat] {
            bars.map { $0.fittingSize.height }
        }

        XCTAssertEqual(heights(), [0, 0])
        state.panes[0].newTab()
        await Task.yield()
        XCTAssertEqual(heights(), [28, 0])
        defaults.set(true, forKey: SettingsKey.alwaysShowTabBar)
        await Task.yield()
        XCTAssertEqual(heights(), [28, 28])
        defaults.set(false, forKey: SettingsKey.alwaysShowTabBar)
        await Task.yield()
        XCTAssertEqual(heights(), [28, 0])
        state.closeTabInActivePane()
        await Task.yield()
        XCTAssertEqual(heights(), [0, 0])
    }

    /// 非表示のウインドウで、タブの背景と横スクロール後の選択位置を確かめる。
    @MainActor func testSelectedTabShowsWindowBackground() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: SettingsKey.alwaysShowTabBar)
        let state = WindowState(defaults: defaults, start: Bundle.main.bundleURL)
        let pane = state.activePane
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 328, height: 100),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: TabBarView(pane: pane, window: state)
            .defaultAppStorage(defaults)
            .background(WindowConfigurator(state: state)))
        // タイトルバーの高さが変わっても、タブ列だけを実寸で描画する。
        view.frame = NSRect(x: 0, y: 0, width: 328, height: 28)
        view.autoresizingMask = [.width]
        window.contentView?.addSubview(view)

        // タブの左端からの距離と下端からの高さをptで指定して、背景の透明度を調べる。
        func background(at x: CGFloat, fromBottom y: CGFloat = 4) throws -> CGFloat {
            window.layoutIfNeeded()
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / view.bounds.width
            return try XCTUnwrap(image.colorAt(x: Int(x * scale), y: image.pixelsHigh - Int(y * scale))).alphaComponent
        }

        window.layoutIfNeeded()
        await Task.yield()
        XCTAssertEqual(window.tabbingMode, .disallowed)
        XCTAssertTrue(state.hostWindow === window)
        XCTAssertEqual(try background(at: 30), 0)
        // 余白と丸めた角にはタブ列の色が残り、角の内側は透明になる。
        XCTAssertGreaterThan(try background(at: 2, fromBottom: 14), 0)
        XCTAssertGreaterThan(try background(at: 298, fromBottom: 14), 0)
        XCTAssertGreaterThan(try background(at: 30, fromBottom: 2), 0)
        XCTAssertGreaterThan(try background(at: 30, fromBottom: 27), 0)
        XCTAssertGreaterThan(try background(at: 5), 0)
        XCTAssertEqual(try background(at: 5, fromBottom: 14), 0)
        // 通常時の「＋」は内側までタブバーの背景と同色になる。
        let margin = try background(at: 298, fromBottom: 14)
        XCTAssertEqual(try background(at: 302, fromBottom: 14), margin)
        XCTAssertEqual(try background(at: 305), margin)
        XCTAssertEqual(try background(at: 323), margin)
        XCTAssertEqual(try background(at: 314), margin)
        pane.newTab()
        await Task.yield()
        XCTAssertGreaterThan(try background(at: 30), 0)
        XCTAssertEqual(try background(at: 170), 0)
        // 追加ボタンを除く300ptに3枚。未選択タブ間の線は上下に6ptずつ空ける。
        pane.newTab()
        await Task.yield()
        let base = try background(at: 98, fromBottom: 14)
        XCTAssertEqual(try background(at: 99, fromBottom: 5), base)
        XCTAssertGreaterThan(try background(at: 99, fromBottom: 14), base)
        XCTAssertEqual(try background(at: 99, fromBottom: 24), base)
        XCTAssertEqual(try background(at: 199, fromBottom: 14), base)
        state.closeTabInActivePane()
        pane.selectPrevious()
        await Task.yield()
        XCTAssertEqual(try background(at: 30), 0)
        XCTAssertGreaterThan(try background(at: 170), 0)
        window.setContentSize(NSSize(width: 130, height: 100))
        pane.selectNext()
        // 横スクロールはレイアウト確定後に反映される。
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(10))
            if try background(at: 30) == 0 { break }
        }
        XCTAssertEqual(view.bounds.width, 130)
        XCTAssertEqual(try background(at: 30), 0)
    }
}
