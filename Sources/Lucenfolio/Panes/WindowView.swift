import SwiftUI

/// ウィンドウの中身。ペインの配置、ツールバー、透け背景、メニュー向けの活性モデルを受け持つ
struct WindowView: View {
    @ViewState private var window = WindowState()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var window = window
        let model = window.activeModel
        VStack(spacing: 0) {
            Theme.paneDividerBorder.frame(height: SplitDivider.Style.line.thickness)
            WindowPanes(window: window)
            TransferProgressView()
        }
        .navigationTitle(model.title)
        .toolbar { toolbar(model) }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .background {
            if window.isFullScreen {
                Theme.background.ignoresSafeArea()
            } else {
                TransparentBackground().ignoresSafeArea()
            }
        }
        .background(WindowConfigurator(state: window))
        .focusedSceneValue(\.browser, model)
        .focusedSceneValue(\.windowState, window)
        .sheet(isPresented: $window.showingConnectServer) { ConnectServerView() }
        .sheet(isPresented: $window.showingGoToFolder) { GoToFolderView(model: model) }
        // Dock のクリックで新しいウィンドウを出せるように、開く手段を AppDelegate に渡す
        .onAppear { AppDelegate.openNewWindow = { openWindow(id: "main") } }
    }

    @ToolbarContentBuilder
    private func toolbar(_ model: BrowserModel) -> some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!model.canGoBack).help(localized("menu.back"))
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!model.canGoForward).help(localized("menu.forward"))
        }
        ToolbarItemGroup {
            Picker(localized("pane.view"), selection: Binding(get: { model.viewStyle }, set: { model.viewStyle = $0 })) {
                Image(systemName: "list.bullet").tag(ViewStyle.list)
                Image(systemName: "square.grid.2x2").tag(ViewStyle.icons)
            }
            .pickerStyle(.segmented)
            toolbarDivider
            Picker(localized("pane.split"), selection: Binding(get: { window.layout }, set: { window.setLayout($0) })) {
                ForEach(PaneLayout.allCases) { layout in
                    Image(systemName: layout.symbol).tag(layout).help(layout.label)
                }
            }
            .pickerStyle(.segmented)
            toolbarDivider
            // 区切りをボタンの背景から外し、表示切り替えと同じ幅（2個で74pt）にそろえる。
            ControlGroup {
                HStack(spacing: 0) {
                    Button { model.makeNewFolder() } label: { Image(systemName: "folder.badge.plus") }
                        .frame(width: 37)
                        .help(localized("menu.newFolder"))
                    Button { model.trashSelection() } label: { Image(systemName: "trash") }
                        .frame(width: 37)
                        .disabled(model.selection.isEmpty)
                        .help(localized("menu.trash"))
                }
            }
        }
    }

    private var toolbarDivider: some View {
        Theme.border.frame(width: 1, height: 18).padding(.horizontal, 4)
    }
}

/// 共有サイドバーはペインのクリックによる活性化の対象外にする。
struct WindowPanes: View {
    let window: WindowState
    @AppStorage(SettingsKey.shareSidebar) private var shareSidebar = false

    private var sharesSidebar: Bool { shareSidebar && window.layout != .single }

    var body: some View {
        SidebarSplit(model: sharesSidebar ? window.activeModel : nil, window: window) {
            switch window.layout {
            case .single:
                pane(0)
            case .vertical, .horizontal:
                splitPanes
            }
        }
    }

    private var splitPanes: some View {
        GeometryReader { geo in
            let axis: Axis = window.layout == .vertical ? .horizontal : .vertical
            let dividerStyle: SplitDivider.Style = .bar
            let total = axis == .horizontal ? geo.size.width : geo.size.height
            // 共有時はタブ1枚と追加ボタンの幅を確保し、個別表示ではサイドバーの幅も残す。
            let minimum: CGFloat = axis == .horizontal ? (sharesSidebar ? 130 : 250) : 160
            SplitPair(axis: axis, firstSize: Binding(
                get: { window.paneSplit > 0 ? window.paneSplit : (total - dividerStyle.thickness) / 2 },
                set: { window.paneSplit = $0 }
            ), minFirst: minimum, minSecond: minimum, dividerStyle: dividerStyle, onDoubleClick: {
                window.paneSplit = 0
            }) {
                pane(0)
            } second: {
                pane(1)
            }
        }
    }

    private func pane(_ index: Int) -> some View {
        let pane = window.panes[min(index, window.panes.count - 1)]
        return PaneView(pane: pane, window: window, showsSidebar: !sharesSidebar)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(pane.id)
    }
}

/// 「サーバへ接続…」の入力欄。よく使うサーバを保存できる
private struct ConnectServerView: View {
    @Environment(\.dismiss) private var dismiss
    @ViewState private var text = ServerConnection.shared.lastURL
    @ViewState private var selected: String?
    @ViewState private var error: String?
    @ViewState private var connecting = false
    private var servers: ServerConnection { ServerConnection.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("server.title")).font(.headline)
            TextField("smb://server/share", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(connect)
            Text(localized("server.password")).font(.caption)
            Text(localized("server.favorites")).font(.caption).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                List(servers.saved, id: \.self, selection: $selected) { url in
                    Text(url)
                        .contextMenu { Button(localized("action.delete")) { servers.remove(url) } }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: true))
                .frame(height: 140)
                // 選択で入力欄に入れ、ダブルクリックで接続する
                .onChange(of: selected) { _, url in if let url { text = url } }
                .onTapGesture(count: 2) { if selected != nil { connect() } }
                // Finder と同じ「＋／−」の操作ボタン
                HStack(spacing: 0) {
                    Button { servers.save(text) } label: { Image(systemName: "plus").frame(width: 22, height: 20) }
                        .help(localized("server.add"))
                        .disabled(ServerConnection.normalized(text).isEmpty
                                  || servers.saved.contains(ServerConnection.normalized(text)))
                    Divider().frame(height: 14)
                    Button {
                        if let selected { servers.remove(selected) }
                        selected = nil
                    } label: { Image(systemName: "minus").frame(width: 22, height: 20) }
                        .help(localized("server.remove"))
                        .disabled(selected == nil)
                }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary)
            }
            .clipShape(.rect(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.separator))
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                if connecting { ProgressView().controlSize(.small) }
                Spacer()
                Button(localized("action.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(localized("server.connect")) { connect() }.keyboardShortcut(.defaultAction)
                    .disabled(connecting || ServerConnection.normalized(text).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func connect() {
        guard !connecting else { return }
        connecting = true
        error = nil
        servers.mount(text) { message, _ in
            connecting = false
            if let message { error = message } else { dismiss() }
        }
    }
}

/// 「フォルダへ移動…」の入力欄。パスを入れて Return で移る（~ と相対パスは展開する）
private struct GoToFolderView: View {
    let model: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @ViewState private var text = ""
    @ViewState private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localized("folder.go")).font(.headline)
            TextField(localized("folder.path"), text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(go)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(localized("action.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(localized("menu.go")) { go() }.keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { text = model.isVirtual ? "" : model.current.path }
    }

    private func go() {
        let expanded = (text.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        // 相対パスは表示中のフォルダから数える
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded)
            : model.currentFolder.appending(path: expanded).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            error = localized("folder.missing")
            return
        }
        model.go(to: url)
        dismiss()
    }
}

struct WindowStateKey: FocusedValueKey { typealias Value = WindowState }

extension FocusedValues {
    var windowState: WindowState? {
        get { self[WindowStateKey.self] }
        set { self[WindowStateKey.self] = newValue }
    }
}
