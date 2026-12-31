import SwiftUI

/// ドラッグで四角を描いて複数選択する（ラバーバンド選択）の状態。
/// 四角の描画は SwiftUI 側（`RubberBandOverlay`）、マウスの追跡は AppKit 側（`RubberBandView`）で行う
@MainActor
@Observable
final class RubberBand {
    /// ドラッグ中の四角（中身の座標系）。nil ならドラッグしていない
    var rect: CGRect?
    /// 四角に重なる項目を返す（表示ごとに差し替える）
    @ObservationIgnored var hits: (CGRect) -> Set<FileItem.ID> = { _ in [] }
    /// ドラッグ開始時の選択（⌘や⇧で既存の選択に足すため）
    @ObservationIgnored fileprivate var base = Set<FileItem.ID>()
    @ObservationIgnored fileprivate var flags = NSEvent.ModifierFlags()
    @ObservationIgnored fileprivate var start = CGPoint.zero
    @ObservationIgnored fileprivate weak var view: RubberBandView.BandView?

    /// 項目の上から始まったドラッグを引き継ぐ（リスト表示の名前以外の列など）。
    /// 以後の mouseDragged / mouseUp も呼び出し側から渡す
    func begin(with event: NSEvent, model: BrowserModel) {
        view?.begin(with: event, model: model)
    }
    func drag(with event: NSEvent) { view?.mouseDragged(with: event) }
    func end() { view?.finish() }
}

/// 中身の背景に敷いて、余白のクリックで選択解除し、ダブルクリックで上のフォルダへ移動し、ドラッグでラバーバンド選択をする
struct RubberBandView: NSViewRepresentable {
    let band: RubberBand
    let model: BrowserModel

    func makeNSView(context: Context) -> BandView { BandView() }

    func updateNSView(_ view: BandView, context: Context) {
        view.band = band
        view.model = model
        band.view = view
    }

    final class BandView: NSView {
        var band: RubberBand?
        var model: BrowserModel?
        private var tracking = false

        /// SwiftUI と同じく左上を原点にする
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        /// 右クリック（⌃クリック）は SwiftUI の contextMenu に渡す
        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent,
               event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                return nil
            }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            guard let model else { return }
            model.requestFocus()
            model.finishRename()
            // 余白のダブルクリックで上のフォルダへ移動
            if event.clickCount == 2, event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]) {
                model.goUp()
                return
            }
            // 余白のクリックは選択解除（⌘⇧なら残す）
            if event.modifierFlags.isDisjoint(with: [.command, .shift]) { model.selection.removeAll() }
            begin(with: event, model: model)
        }

        func begin(with event: NSEvent, model: BrowserModel) {
            guard let band else { return }
            tracking = true
            band.start = convert(event.locationInWindow, from: nil)
            band.base = model.selection
            band.flags = event.modifierFlags
            band.rect = nil
        }

        override func mouseDragged(with event: NSEvent) {
            guard tracking, let band, let model else { return }
            autoscroll(with: event)
            let point = convert(event.locationInWindow, from: nil)
            let rect = CGRect(origin: band.start, size: .zero).union(CGRect(origin: point, size: .zero))
            // 少し動くまでは四角を出さない
            guard band.rect != nil || max(rect.width, rect.height) >= 4 else { return }
            band.rect = rect
            let hits = band.hits(rect)
            if band.flags.contains(.command) {
                model.selection = band.base.symmetricDifference(hits)
            } else if band.flags.contains(.shift) {
                model.selection = band.base.union(hits)
            } else {
                model.selection = hits
            }
        }

        override func mouseUp(with event: NSEvent) { finish() }

        func finish() {
            tracking = false
            band?.rect = nil
        }
    }
}

/// ドラッグ中の四角を描く。中身の上に重ねる（マウスは下へ通す）
struct RubberBandOverlay: View {
    let band: RubberBand

    var body: some View {
        if let rect = band.rect {
            Rectangle()
                .fill(Theme.accent.opacity(0.15))
                .stroke(Theme.accent.opacity(0.6), lineWidth: 1)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false)
        }
    }
}

/// アイコン表示でセルの位置を集めるためのキー
struct ItemFrameKey: PreferenceKey {
    static let defaultValue: [FileItem.ID: CGRect] = [:]
    static func reduce(value: inout [FileItem.ID: CGRect], nextValue: () -> [FileItem.ID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}
