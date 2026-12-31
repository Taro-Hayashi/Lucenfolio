import SwiftUI
import XCTest
@testable import Lucenfolio

final class TabWheelScrollTests: XCTestCase {
    @MainActor func testWheelDirectionsAndLimits() throws {
        _ = NSApplication.shared
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 28))
        let wheel = TabWheelScroll.WheelView(frame: NSRect(x: 0, y: 0, width: 500, height: 28))
        scroll.documentView = wheel
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 150, y: 0))
        func move(_ x: CGFloat, _ y: CGFloat, precise: Bool = false, inverted: Bool = false) -> CGFloat {
            XCTAssertTrue(wheel.scroll(dx: x, dy: y, precise: precise, inverted: inverted))
            return clip.bounds.minX
        }
        XCTAssertEqual(move(0, 1), 132)
        XCTAssertEqual(move(0, -1), 150)
        XCTAssertEqual(move(1, 0), 132)
        XCTAssertEqual(move(-1, 0), 150)
        XCTAssertEqual(move(0, -1, inverted: true), 132)
        XCTAssertEqual(move(0, 1, inverted: true), 150)
        XCTAssertEqual(move(2, 8, precise: true), 144)
        XCTAssertEqual(move(-8, 2, precise: true), 150)
        wheel.reversed = true
        XCTAssertEqual(move(0, 1), 168)
        XCTAssertEqual(move(1, 0), 186)
        XCTAssertEqual(move(-8, 0, precise: true), 180)
        XCTAssertEqual(move(0, 100), 300)
        XCTAssertEqual(move(-100, 0), 0)
        wheel.setFrameSize(clip.bounds.size)
        XCTAssertFalse(wheel.scroll(dx: 0, dy: 1, precise: false, inverted: false))
    }

    @MainActor func testOverflowScrollsOnlyTheTabListAndObservesSettings() async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = WindowState(defaults: defaults, start: Bundle.main.bundleURL)
        let pane = state.activePane
        let selected = pane.selected
        pane.newTab()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 28),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: TabBarView(pane: pane, window: state).defaultAppStorage(defaults))
        window.contentView = view
        func findWheel(_ view: NSView) -> TabWheelScroll.WheelView? {
            if let wheel = view as? TabWheelScroll.WheelView { return wheel }
            for child in view.subviews {
                if let wheel = findWheel(child) { return wheel }
            }
            return nil
        }
        window.layoutIfNeeded()
        XCTAssertNil(findWheel(view))
        pane.newTab()
        pane.newTab()
        pane.select(selected)
        window.layoutIfNeeded()
        await Task.yield()
        let wheel = try XCTUnwrap(findWheel(view))
        let clip = try XCTUnwrap(wheel.enclosingScrollView?.contentView)
        XCTAssertEqual(clip.bounds.width, 292)
        let point = NSPoint(x: 50, y: 14)
        XCTAssertTrue(wheel.containsWheelEvent(in: window, at: point))
        XCTAssertFalse(wheel.containsWheelEvent(in: nil, at: point))
        XCTAssertFalse(wheel.containsWheelEvent(in: window, at: NSPoint(x: 310, y: 14))) // ＋ボタン
        XCTAssertFalse(wheel.containsWheelEvent(in: window, at: NSPoint(x: 50, y: -10)))
        XCTAssertTrue(wheel.scroll(dx: 0, dy: -1, precise: false, inverted: false))
        XCTAssertGreaterThan(clip.bounds.minX, 0)
        XCTAssertTrue(wheel.containsWheelEvent(in: window, at: point))
        XCTAssertTrue(pane.selected === selected)
        defaults.set(true, forKey: SettingsKey.reverseTabScroll)
        await Task.yield()
        window.layoutIfNeeded()
        XCTAssertTrue(wheel.reversed)
        XCTAssertTrue(wheel.scroll(dx: 0, dy: -100, precise: false, inverted: false))
        XCTAssertEqual(clip.bounds.minX, 0)
        XCTAssertTrue(pane.selected === selected)
        pane.closeOtherTabs(than: selected)
        await Task.yield()
        window.layoutIfNeeded()
        XCTAssertNil(findWheel(view))
    }
}
