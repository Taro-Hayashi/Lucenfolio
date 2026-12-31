import SwiftUI
import UniformTypeIdentifiers

/// ファイルのドラッグと区別し、同じウィンドウのタブだけを移動する。
struct TabDrag: Codable, Transferable {
    let id: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "io.github.Taro-Hayashi.lucenfolio.tab"))
            .visibility(.ownProcess)
    }
}

/// タブが増えたときはタブ列だけを横スクロールし、追加ボタンは右端に残す。
struct TabBarView: View {
    let pane: PaneState
    let window: WindowState
    @AppStorage(SettingsKey.alwaysShowTabBar) private var alwaysShowTabBar = false
    @AppStorage(SettingsKey.reverseTabScroll) private var reverseTabScroll = false
    @ViewState private var hoveringAddButton = false
    @ViewState private var targetingEnd = false
    private static let minimumTabWidth: CGFloat = 96

    private struct ScrollTarget: Equatable {
        let id: UUID
        let index: Int
        let width: CGFloat
    }

    var body: some View {
        if alwaysShowTabBar || pane.tabs.count > 1 {
            bar
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            GeometryReader { geometry in
                let count = CGFloat(pane.tabs.count)
                let width = max(Self.minimumTabWidth, geometry.size.width / count)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 0) {
                            ForEach(Array(pane.tabs.enumerated()), id: \.element.id) { index, model in
                                TabItem(model: model, pane: pane, window: window, width: width, index: index)
                                    .id(model.id)
                            }
                        }
                        .background {
                            if Self.minimumTabWidth * count > geometry.size.width {
                                TabWheelScroll(reversed: reverseTabScroll)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .clipped()
                    .task(id: ScrollTarget(id: pane.selected.id, index: pane.selectedIndex, width: geometry.size.width)) {
                        // タブ追加と幅の変更が重なる場合も、新しいレイアウトが確定してから移動する。
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        proxy.scrollTo(pane.selected.id, anchor: .center)
                    }
                }
            }
            Button { pane.newTab() } label: {
                Image(systemName: "plus")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.mutedControl)
            .help(localized("menu.newTab"))
            .accessibilityLabel(localized("menu.newTab"))
            .background { TabBackground(isSelected: false, hovering: hoveringAddButton, circular: true) }
            .overlay {
                if targetingEnd { TabShape(circular: true).fill(Theme.dropTarget).allowsHitTesting(false) }
            }
            .onHover { hoveringAddButton = $0 }
            .dropDestination(for: TabDrag.self) { tabs, _ in
                guard let tab = tabs.first else { return false }
                return window.moveTab(tab.id, to: pane, at: pane.tabs.count)
            } isTargeted: { targetingEnd = $0 }
        }
        .frame(height: 28)
        .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
    }
}

/// 選択・ホバー・ドロップでタブは角丸、「＋」は正円にし、余白の色は変えない。
private struct TabShape: Shape {
    var margin = false
    var circular = false

    func path(in rect: CGRect) -> Path {
        Path { path in
            if margin { path.addRect(rect) }
            if circular {
                path.addPath(Circle().path(in: rect.insetBy(dx: 3, dy: 3)))
            } else {
                path.addRoundedRect(in: rect.insetBy(dx: 4, dy: 3),
                                    cornerSize: CGSize(width: 9, height: 9), style: .continuous)
            }
        }
    }
}

struct TabBackground: View {
    let isSelected: Bool
    let hovering: Bool
    var circular = false

    var body: some View {
        let base = Color.black.opacity(0.12)
        if isSelected || hovering {
            ZStack {
                TabShape(margin: true, circular: circular).fill(base, style: FillStyle(eoFill: true))
                if !isSelected {
                    TabShape(circular: circular).fill(Color.black.opacity(0.07))
                }
            }
        } else {
            base
        }
    }
}

private struct TabItem: View {
    let model: BrowserModel
    let pane: PaneState
    let window: WindowState
    let width: CGFloat
    let index: Int
    @ViewState private var hovering = false
    @ViewState private var targeted = false

    private var isSelected: Bool { pane.selected === model }

    var body: some View {
        ZStack(alignment: .leading) {
            Text(model.title)
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(isSelected ? Theme.text : Theme.muted)
                .padding(.horizontal, 22)
                .frame(width: width, height: 28)
                .contentShape(Rectangle())
                .onTapGesture { pane.select(model) }
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .draggable(TabDrag(id: model.id))
            Button { window.closeTab(model, in: pane) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.mutedControl)
            .accessibilityLabel(localized("menu.closeTab"))
            .padding(.leading, 3)
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
        }
        .background { TabBackground(isSelected: isSelected, hovering: hovering) }
        .overlay(alignment: .trailing) {
            if !isSelected && index + 1 != pane.selectedIndex {
                Theme.border.frame(width: 1).padding(.vertical, 6)
            }
        }
        .overlay { if targeted { TabShape().fill(Theme.dropTarget).allowsHitTesting(false) } }
        .onHover { hovering = $0 }
        .contextMenu {
            Button(localized("menu.closeTab")) { window.closeTab(model, in: pane) }
            Button(localized("menu.closeOtherTabs")) { pane.closeOtherTabs(than: model) }
                .disabled(pane.tabs.count == 1)
        }
        .dropDestination(for: TabDrag.self) { tabs, location in
            guard let tab = tabs.first else { return false }
            let insertion = location.x < width / 2 ? index : index + 1
            return window.moveTab(tab.id, to: pane, at: insertion)
        } isTargeted: { targeted = $0 }
    }
}
