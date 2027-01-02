import SwiftUI

/// 1枚のタブの中身: サイドバー｜（タブ列＋本体）、キー操作
struct BrowserContentView<TabBar: View>: View {
    let model: BrowserModel
    /// 活性ペインのタブかどうか（表示時にフォーカスを取るのは活性ペインだけ）
    let isActive: Bool
    let showsSidebar: Bool
    let window: WindowState
    @ViewBuilder let tabBar: () -> TabBar
    /// キー操作のフォーカスを得たときに呼ぶ（ペインの活性化）
    let onActivate: () -> Void
    /// キー操作（スペース、↑↓、Return）を受けるフォーカス
    @FocusState private var focused: Bool
    @AppStorage(SettingsKey.showPathBar) private var showPathBar = false
    @AppStorage(SettingsKey.pathBarPosition) private var pathBarPosition = PathBarPosition.bottom
    @AppStorage(SettingsKey.showStatusBar) private var showStatusBar = true

    private struct FocusRequest: Equatable {
        let tab: UUID
        let count: Int
    }

    private struct ListIdentity: Hashable {
        let tab: UUID
        let folder: URL
        let generation: Int
    }

    var body: some View {
        SidebarSplit(model: showsSidebar ? model : nil, window: window) {
            VStack(spacing: 0) {
                // 分割中の操作対象を示す線は、タブの上余白に重ねず独立した行にする。
                if window.layout != .single {
                    (isActive ? Theme.accent : Theme.border).frame(height: 2).allowsHitTesting(false)
                }
                tabBar()
                if showPathBar, pathBarPosition == .top { PathBarView(model: model, position: .top) }
                Group {
                    switch model.viewStyle {
                    case .list: FileListView(model: model)
                    case .icons: FileIconView(model: model)
                    }
                }
                // フォルダを移ったら一覧を作り直す。前のスクロール位置が残ると、項目の少ないフォルダで真っ白になる
                .id(ListIdentity(tab: model.id, folder: model.current, generation: model.listGeneration))
                // 下端はパスバーを優先し、ないときに項目数と空き容量を出す
                if showPathBar, pathBarPosition == .bottom {
                    PathBarView(model: model, position: .bottom)
                } else if showStatusBar {
                    StatusBarView(model: model)
                }
            }
            .fileDrop(model: model, into: model.currentFolder)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onChange(of: isActive, initial: true) { _, active in
            if active { focused = true }
        }
        .onChange(of: model.id) { _, _ in
            if isActive { focused = true }
        }
        .onChange(of: focused) { _, focused in if focused { onActivate() } }
        // 名前変更が終わったら、テキスト欄に移っていたフォーカスを本体へ戻す
        .onChange(of: model.renaming) { _, renaming in
            if isActive && renaming == nil { focused = true }
        }
        // 移動元で隣のタブに切り替わったとき、以前のフォーカス要求を再実行しない。
        .onChange(of: FocusRequest(tab: model.id, count: model.focusRequest)) { old, new in
            if old.tab == new.tab { focused = true }
        }
        .onChange(of: model.selection) { _, _ in QuickLook.shared.selectionChanged(in: model) }
        .onKeyPress(.space) {
            guard model.renaming == nil else { return .ignored }
            QuickLook.shared.toggle(model)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard model.renaming == nil else { return .ignored }
            model.moveSelection(.up)
            return .handled
        }
        .onKeyPress(.downArrow) {
            guard model.renaming == nil else { return .ignored }
            model.moveSelection(.down)
            return .handled
        }
        // ←→ はリスト表示では選択中のフォルダを畳む／展開し、アイコン表示では隣の項目へ移る
        .onKeyPress(.rightArrow) { horizontalArrow(.right) }
        .onKeyPress(.leftArrow) { horizontalArrow(.left) }
        .onKeyPress(.return) {
            guard model.renaming == nil, model.selection.count == 1 else { return .ignored }
            model.beginRename()
            return .handled
        }
        .modifier(DeletionConfirmation(model: model))
        .alert(localized("folder.openFailed"), isPresented: Binding(
            get: { model.accessDeniedFolder != nil }, set: { if !$0 { model.accessDeniedFolder = nil } }),
            presenting: model.accessDeniedFolder
        ) { _ in
            Button(localized("folder.permissions")) {
                let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!
                NSWorkspace.shared.open(url)
            }
            Button(localized("action.close"), role: .cancel) {}
        } message: { folder in
            Text(localized("folder.noAccess", folder.lastPathComponent))
        }
        .alert(localized("file.failed"), isPresented: Binding(
            get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

/// 操作元のタブを表示しているウィンドウにだけ、確認シートを出す。
struct DeletionConfirmation: ViewModifier {
    @Bindable var model: BrowserModel

    func body(content: Content) -> some View {
        content.sheet(item: $model.pendingDeletion) { request in
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: request.confirmationTitle).font(.headline)
                    Text(request.confirmationMessage).font(.system(size: 12))
                }
                .padding(.horizontal, 6)
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button(role: .cancel) { model.pendingDeletion = nil } label: {
                        Text(localized("action.cancel"))
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(.primary.opacity(0.08), in: Capsule())
                    }
                    .keyboardShortcut(.defaultAction)
                    Button(role: .destructive) { model.confirmDeletion(request) } label: {
                        Text(localized("action.delete"))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(.red.opacity(0.2), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
            }
            .frame(width: 228)
            .padding(16)
            .onExitCommand { model.pendingDeletion = nil }
        }
    }
}

extension BrowserContentView {
    private func horizontalArrow(_ direction: BrowserModel.Direction) -> KeyPress.Result {
        guard model.renaming == nil else { return .ignored }
        if model.viewStyle == .icons {
            model.moveSelection(direction)
            return .handled
        }
        let expand = direction == .right
        for item in model.items where model.selection.contains(item.id) && item.isBrowsable
            && model.isExpanded(item) != expand {
            model.toggleExpand(item)
        }
        return .handled
    }
}

struct BrowserKey: FocusedValueKey { typealias Value = BrowserModel }

extension FocusedValues {
    var browser: BrowserModel? {
        get { self[BrowserKey.self] }
        set { self[BrowserKey.self] = newValue }
    }
}
