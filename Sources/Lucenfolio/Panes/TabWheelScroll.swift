import SwiftUI

/// 横にあふれたタブ列の中に置き、既存の ScrollView の表示位置だけを動かす。
struct TabWheelScroll: NSViewRepresentable {
    let reversed: Bool

    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ view: WheelView, context: Context) { view.reversed = reversed }
    static func dismantleNSView(_ view: WheelView, coordinator: ()) { view.stopMonitoring() }

    final class WheelView: NSView {
        var reversed = false
        private var monitor: Any?

        // タブのクリック、ドラッグ、コンテキストメニューには介入しない。
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.containsWheelEvent(in: event.window, at: event.locationInWindow) else { return event }
                let handled = self.scroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                                          precise: event.hasPreciseScrollingDeltas,
                                          inverted: event.isDirectionInvertedFromDevice)
                return handled ? nil : event
            }
        }

        func containsWheelEvent(in eventWindow: NSWindow?, at location: NSPoint) -> Bool {
            guard let window, eventWindow === window, !isHiddenOrHasHiddenAncestor else { return false }
            return visibleRect.contains(convert(location, from: nil))
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        /// 斜めの入力では大きい軸だけを使う。端でも同じイベントを標準の横スクロールに重ねて渡さない。
        func scroll(dx: CGFloat, dy: CGFloat, precise: Bool, inverted: Bool) -> Bool {
            guard let scrollView = enclosingScrollView, let document = scrollView.documentView else { return false }
            let clip = scrollView.contentView
            let limit = document.frame.width - clip.bounds.width
            guard limit > 0 else { return false }

            // ホイールは1単位18pt、トラックパッドなどの精密な入力は移動量の75%で動かす。
            let delta = abs(dx) >= abs(dy) ? dx : dy
            let distance = delta * (precise ? 0.75 : (inverted ? -18 : 18))
            var origin = clip.bounds.origin
            origin.x = min(max(origin.x + (reversed ? distance : -distance), 0), limit)
            clip.scroll(to: origin)
            scrollView.reflectScrolledClipView(clip)
            return true
        }
    }
}
