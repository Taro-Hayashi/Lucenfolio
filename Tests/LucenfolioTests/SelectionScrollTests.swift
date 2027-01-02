import SwiftUI
import XCTest
@testable import Lucenfolio

final class SelectionScrollTests: XCTestCase {
    @MainActor func testReselectLastItemInList() async throws {
        try await checkReselection(in: .list)
    }

    @MainActor func testReselectLastItemInIcons() async throws {
        try await checkReselection(in: .icons)
    }

    @MainActor private func checkReselection(in style: ViewStyle) async throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        for n in 1...60 {
            try fm.createDirectory(at: folder.appendingPathComponent("item-\(n)"), withIntermediateDirectories: false)
        }

        // 表示方法の保存が、ほかのテストに影響しないようにする
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let model = BrowserModel(start: folder, defaults: defaults)
        model.viewStyle = style
        let last = try XCTUnwrap(model.items.last).id
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 240),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: Group {
            if style == .list { FileListView(model: model) } else { FileIconView(model: model) }
        })
        window.contentView = host
        window.layoutIfNeeded()

        func findScrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = findScrollView(in: child) { return scroll }
            }
            return nil
        }
        let scroll = try XCTUnwrap(findScrollView(in: host))
        func waitForScroll(_ ready: () -> Bool) async throws {
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(10))
                window.layoutIfNeeded()
                if ready() { return }
            }
        }
        try await waitForScroll { (scroll.documentView?.frame.height ?? 0) > scroll.documentVisibleRect.height }
        let top = scroll.documentVisibleRect.minY
        model.moveSelection(by: -1)
        try await waitForScroll { scroll.documentVisibleRect.minY > top }
        let bottom = scroll.documentVisibleRect.minY
        XCTAssertGreaterThan(bottom, top)

        // 先頭まで手動で戻り、余白クリックで選択を解除してからもう一度 ↑ を押す。
        scroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        scroll.reflectScrolledClipView(scroll.contentView)
        model.selection.removeAll()
        try await waitForScroll { scroll.documentVisibleRect.minY == top }
        XCTAssertEqual(scroll.documentVisibleRect.minY, top, accuracy: 1)
        model.moveSelection(by: -1)
        try await waitForScroll { abs(scroll.documentVisibleRect.minY - bottom) <= 1 }
        XCTAssertEqual(model.selection, [last])
        XCTAssertEqual(scroll.documentVisibleRect.minY, bottom, accuracy: 1)
    }
}
