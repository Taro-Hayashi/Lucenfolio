import SwiftUI

/// 2つのビューを仕切りで分ける自前の分割ビュー。
/// HSplitView/VSplitView はツールバーの下まで仕切りが伸び、仕切りの位置も外から扱えないため使わない。
struct SplitPair<First: View, Second: View>: View {
    let axis: Axis
    /// 先頭側の大きさ（ピクセル）
    @Binding var firstSize: CGFloat
    var minFirst: CGFloat = 100
    var minSecond: CGFloat = 100
    /// 仕切りの見た目（線なし・細い線・帯＋つまみ）
    var dividerStyle: SplitDivider.Style = .line
    /// 仕切りのダブルクリック時の処理
    var onDoubleClick: (() -> Void)? = nil
    @ViewBuilder let first: () -> First
    @ViewBuilder let second: () -> Second
    @ViewState private var dragBase: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let total = axis == .horizontal ? geo.size.width : geo.size.height
            let size = clamp(firstSize, total: total)
            layout {
                first()
                    .frame(width: axis == .horizontal ? size : nil, height: axis == .vertical ? size : nil)
                    .clipped()
                SplitDivider(axis: axis, style: dividerStyle, onDrag: { translation in
                    let base = dragBase ?? size
                    dragBase = base
                    firstSize = clamp(base + translation, total: total)
                }, onEnd: {
                    dragBase = nil
                }, onDoubleClick: onDoubleClick.map { action in
                    {
                        dragBase = nil
                        action()
                    }
                })
                second().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            }
        }
    }

    @ViewBuilder private func layout<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if axis == .horizontal {
            HStack(spacing: 0, content: content)
        } else {
            VStack(spacing: 0, content: content)
        }
    }

    private func clamp(_ value: CGFloat, total: CGFloat) -> CGFloat {
        guard total > 0 else { return value }
        let divider = dividerStyle.thickness
        return min(max(value, minFirst), max(total - minSecond - divider, minFirst))
    }
}

/// 分割の仕切り。ドラッグの当たり判定は見た目より少し広く取る。
struct SplitDivider: View {
    enum Style {
        /// 線を描かず幅・高さを持たない（つまみだけを境界の上に重ねる）
        case none
        /// 1pt の細い仕切り線
        case line
        /// 区切り帯＋中央のドラッグ用つまみ（ペイン分割向け）
        case bar

        var thickness: CGFloat {
            switch self {
            case .none: 0
            case .line: 1
            case .bar: 8
            }
        }

        var grip: CGFloat {
            switch self {
            case .none, .line: 9
            case .bar: 12
            }
        }
    }

    let axis: Axis
    var style: Style = .line
    let onDrag: (CGFloat) -> Void
    let onEnd: () -> Void
    var onDoubleClick: (() -> Void)? = nil
    @ViewState private var hovering = false
    @ViewState private var dragging = false

    private var isHighlighted: Bool { hovering || dragging }

    var body: some View {
        dividerBody
            .overlay {
                Color.clear
                    .frame(width: axis == .horizontal ? style.grip : nil, height: axis == .vertical ? style.grip : nil)
                    .contentShape(Rectangle())
                    .modifier(Grip(
                        axis: axis,
                        hovering: $hovering,
                        dragging: $dragging,
                        onDrag: onDrag,
                        onEnd: onEnd,
                        onDoubleClick: onDoubleClick
                    ))
            }
            .zIndex(1)
    }

    private var dividerLine: some View {
        Theme.paneDividerBorder
            .frame(width: axis == .horizontal ? Style.line.thickness : nil,
                   height: axis == .vertical ? Style.line.thickness : nil)
    }

    @ViewBuilder private var dividerBody: some View {
        switch style {
        case .none:
            Color.clear
                .frame(width: axis == .horizontal ? 0 : nil, height: axis == .vertical ? 0 : nil)
        case .line:
            dividerLine
        case .bar:
            ZStack {
                Theme.paneDivider
                Capsule()
                    .fill(isHighlighted ? Theme.accent : Theme.mutedControl.opacity(0.75))
                    .frame(width: axis == .vertical ? 36 : 3, height: axis == .vertical ? 3 : 36)
            }
            .frame(maxWidth: axis == .vertical ? .infinity : style.thickness,
                   maxHeight: axis == .horizontal ? .infinity : style.thickness)
            .frame(width: axis == .horizontal ? style.thickness : nil,
                   height: axis == .vertical ? style.thickness : nil)
            .overlay(alignment: axis == .vertical ? .top : .leading) {
                dividerLine
            }
            .overlay(alignment: axis == .vertical ? .bottom : .trailing) {
                dividerLine
            }
        }
    }

    private struct Grip: ViewModifier {
        let axis: Axis
        @Binding var hovering: Bool
        @Binding var dragging: Bool
        let onDrag: (CGFloat) -> Void
        let onEnd: () -> Void
        let onDoubleClick: (() -> Void)?
        @ViewState private var handledDoubleClick = false
        @ViewState private var lastClickTime: Date?
        @ViewState private var lastClickLocation: CGPoint?

        func body(content: Content) -> some View {
            content
                .onHover { inside in
                    hovering = inside
                    if inside {
                        (axis == .horizontal ? NSCursor.resizeLeftRight : .resizeUpDown).set()
                    } else if !dragging {
                        NSCursor.arrow.set()
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            if !dragging {
                                dragging = true
                                (axis == .horizontal ? NSCursor.resizeLeftRight : .resizeUpDown).set()
                                if let onDoubleClick, isDoubleClick(value: value) {
                                    handledDoubleClick = true
                                    onDoubleClick()
                                    return
                                }
                                handledDoubleClick = false
                            }
                            guard !handledDoubleClick else { return }
                            let translation = axis == .horizontal ? value.translation.width : value.translation.height
                            if translation != 0 {
                                onDrag(translation)
                            }
                        }
                        .onEnded { value in
                            let wasDoubleClick = handledDoubleClick
                            dragging = false
                            handledDoubleClick = false
                            if !hovering { NSCursor.arrow.set() }
                            onEnd()
                            if wasDoubleClick {
                                lastClickTime = nil
                                lastClickLocation = nil
                            } else if hypot(value.translation.width, value.translation.height) <= 4 {
                                lastClickTime = value.time
                                lastClickLocation = value.startLocation
                            } else {
                                lastClickTime = nil
                                lastClickLocation = nil
                            }
                        })
        }

        private func isDoubleClick(value: DragGesture.Value) -> Bool {
            guard NSEvent.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]) else {
                return false
            }
            if let event = NSApp.currentEvent,
               event.type == .leftMouseDown || event.type == .leftMouseUp {
                return event.clickCount == 2
            }
            guard let lastTime = lastClickTime, let lastLocation = lastClickLocation else {
                return false
            }
            let dt = value.time.timeIntervalSince(lastTime)
            let distance = hypot(value.startLocation.x - lastLocation.x, value.startLocation.y - lastLocation.y)
            return dt <= NSEvent.doubleClickInterval && distance <= 6
        }
    }
}
