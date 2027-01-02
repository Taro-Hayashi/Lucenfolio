import SwiftUI

/// 個別表示ではペイン内、共有表示では分割領域全体の左側に置く。
struct SidebarSplit<Content: View>: View {
    let model: BrowserModel?
    @Bindable var window: WindowState
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let model {
            SplitPair(axis: .horizontal, firstSize: $window.sidebarWidth, minFirst: 120, minSecond: 300) {
                SidebarView(model: model, window: window)
            } second: {
                content()
            }
        } else {
            content()
        }
    }
}

struct SidebarView: View {
    let model: BrowserModel
    let window: WindowState
    private var store: SidebarStore { SidebarStore.shared }
    @ViewState private var drag: Drag?
    @ViewState private var addTargeted = false
    @AppStorage(SettingsKey.showNetwork) private var showNetwork = true
    private var network: NetworkServers { NetworkServers.shared }

    /// 行の高さ。ドラッグでの並べ替えは行の高さを単位に移動先を決める
    static let rowHeight: CGFloat = 22
    private static let spacing: CGFloat = 2

    private struct Drag { let section: SidebarSection; let index: Int; var offset: CGFloat }
    /// 見出しのドラッグで動かしているまとまり
    private struct SectionDrag { let section: SidebarSection; var offset: CGFloat }
    @ViewState private var sectionDrag: SectionDrag?
    @ViewState private var heights: [SidebarSection: CGFloat] = [:]
    private static let space = "sidebar"

    private var visibleSections: [SidebarSection] { store.sections.filter { $0 != .network || showNetwork } }

    var body: some View {
        // List(.sidebar) は独自の背景を持つため、ScrollView で組んで本体と同じ透け方にする
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(visibleSections, id: \.self) { section in
                    let dragging = sectionDrag?.section == section
                    VStack(alignment: .leading, spacing: Self.spacing) { content(of: section) }
                        .background(GeometryReader { geo in
                            Color.clear.onChange(of: geo.size.height, initial: true) { _, height in heights[section] = height }
                        })
                        .opacity(dragging ? 0.7 : 1)
                        .offset(y: dragging ? sectionDrag?.offset ?? 0 : 0)
                        .zIndex(dragging ? 1 : 0)
                }
            }
            .padding(8)
            .coordinateSpace(name: Self.space)
        }
        .background(Theme.sidebar)
        .onChange(of: showNetwork, initial: true) { _, show in network.setBrowsing(show) }
    }

    private func isCurrent(_ url: URL) -> Bool { url.standardizedFileURL == model.current.standardizedFileURL }

    /// 取り出す前に、そのボリュームを表示中ならホームへ移る（開いたままだとアンマウントが失敗する）
    private func eject(_ url: URL) {
        let volume = url.standardizedFileURL.path
        let current = model.current.standardizedFileURL.path
        if current == volume || current.hasPrefix(volume + "/") {
            model.go(to: FileManager.default.homeDirectoryForCurrentUser)
        }
        store.eject(url)
    }

    @ViewBuilder private func content(of section: SidebarSection) -> some View {
        switch section {
        case .favorites:
            header(localized("sidebar.favorites"), section) { EmptyView() }
                .modifier(AddFavoriteDrop(store: store, targeted: $addTargeted))
            ForEach(Array(store.favorites.enumerated()), id: \.element.id) { index, entry in
                SidebarRow(url: entry.url, model: model, isCurrent: isCurrent(entry.url)) {
                    Button(localized("menu.openTab")) { model.openInNewTab?(entry.url) }
                    Button(localized("menu.info")) { ItemInfoPanel.shared.show([entry.url]) }
                    Divider()
                    Button(localized("menu.removeSidebar")) { store.removeFavorite(id: entry.id) }
                }
                .modifier(reorder(.favorites, index: index, count: store.favorites.count))
            }
            // 一覧の直下にもフォルダを落としてお気に入りに追加できる
            gap.modifier(AddFavoriteDrop(store: store, targeted: $addTargeted))
        case .volumes:
            header(localized("sidebar.locations"), section) { volumeMenu }
            ForEach(Array(store.volumes.enumerated()), id: \.element) { index, url in
                let ejectable = SidebarStore.isEjectable(url)
                SidebarRow(url: url, model: model, isCurrent: isCurrent(url),
                           onEject: ejectable ? { eject(url) } : nil) {
                    Button(localized("menu.openTab")) { model.openInNewTab?(url) }
                    Button(localized("menu.info")) { ItemInfoPanel.shared.show([url]) }
                    if ejectable {
                        Button(localized("sidebar.eject", FileManager.default.displayName(atPath: url.path))) { eject(url) }
                    }
                    Divider()
                    Button(localized("menu.removeSidebar")) { store.removeVolume(url) }
                }
                .modifier(reorder(.volumes, index: index, count: store.volumes.count))
            }
            gap
        case .network:
            let servers = network.servers
            header(localized("sidebar.network"), section) { networkMenu }
            ForEach(Array(servers.enumerated()), id: \.element.id) { index, server in
                ServerRow(server: server, model: model)
                    .modifier(reorder(.network, index: index, count: servers.count))
            }
            gap
        }
    }

    /// まとまりの間の余白
    private var gap: some View { Color.clear.frame(height: 10).contentShape(Rectangle()) }

    /// 見出し。上下にドラッグするか、右クリックメニューで、まとまりごと並べ替える
    private func header<Menu: View>(_ title: String, _ section: SidebarSection,
                                    @ViewBuilder menu: () -> Menu) -> some View {
        let visible = visibleSections
        let index = visible.firstIndex(of: section) ?? 0
        let extra = menu()
        return Text(title).font(.caption.bold()).foregroundStyle(Theme.muted)
            .padding(.leading, 6).padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // 見出しもまとまりと一緒に動くので、ドラッグ量はサイドバー全体の座標系で測る
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                    .onChanged { sectionDrag = SectionDrag(section: section, offset: $0.translation.height) }
                    .onEnded { value in
                        sectionDrag = nil
                        let to = SidebarSection.destination(from: index, offset: value.translation.height,
                                                            heights: visible.map { heights[$0] ?? 0 })
                        store.moveSection(from: index, to: to, visible: visible)
                    })
            .contextMenu {
                Button(localized("settings.menuUp")) { store.moveSection(from: index, to: index - 1, visible: visible) }
                    .disabled(index == 0)
                Button(localized("settings.menuDown")) { store.moveSection(from: index, to: index + 1, visible: visible) }
                    .disabled(index == visible.count - 1)
                if Menu.self != EmptyView.self { Divider() }
                extra
            }
    }

    /// 「場所」の見出しの右クリック: 外したボリュームを戻す
    @ViewBuilder private var volumeMenu: some View {
        Button(localized("menu.connect")) { window.showingConnectServer = true }
        if !store.hiddenVolumes.isEmpty {
            Divider()
            ForEach(store.hiddenVolumes, id: \.key) { volume in
                Button(localized("sidebar.add", volume.name)) { store.restoreVolume(key: volume.key) }
            }
        }
    }

    /// 「共有」の見出しの右クリック: 外したサーバを戻す
    @ViewBuilder private var networkMenu: some View {
        Button(localized("menu.connect")) { window.showingConnectServer = true }
        if !network.hiddenServers.isEmpty {
            Divider()
            ForEach(network.hiddenServers, id: \.address) { server in
                Button(localized("sidebar.add", server.name)) { network.restore(address: server.address) }
            }
        }
    }

    /// ヘッダーやその周りにフォルダを落とすとお気に入りに追加する（行への投下はファイル操作のまま）
    private struct AddFavoriteDrop: ViewModifier {
        let store: SidebarStore
        @Binding var targeted: Bool
        func body(content: Content) -> some View {
            content
                .background(targeted ? Theme.dropTarget : .clear, in: .rect(cornerRadius: 5))
                .dropDestination(for: URL.self) { urls, _ in
                    urls.map { store.addFavorite($0) }.contains(true)
                } isTargeted: { targeted = $0 }
        }
    }

    /// 行を上下にドラッグして同じセクション内で並べ替える
    private func reorder(_ section: SidebarSection, index: Int, count: Int) -> some ViewModifier {
        Reorder(section: section, index: index, count: count, drag: $drag) { from, to in
            switch section {
            case .favorites: store.moveFavorite(from: from, to: to)
            case .volumes: store.moveVolume(from: from, to: to)
            case .network: network.move(from: from, to: to)
            }
        }
    }

    private struct Reorder: ViewModifier {
        let section: SidebarSection
        let index: Int
        let count: Int
        @Binding var drag: Drag?
        let move: (Int, Int) -> Void

        private var isDragging: Bool { drag?.section == section && drag?.index == index }

        func body(content: Content) -> some View {
            content
                .offset(y: isDragging ? drag?.offset ?? 0 : 0)
                .zIndex(isDragging ? 1 : 0)
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in drag = Drag(section: section, index: index, offset: value.translation.height) }
                        .onEnded { value in
                            drag = nil
                            let stride = SidebarView.rowHeight + SidebarView.spacing
                            let to = min(max(index + Int((value.translation.height / stride).rounded()), 0), count - 1)
                            move(index, to)
                        })
        }
    }
}

private struct SidebarRow<Menu: View>: View {
    let url: URL
    let model: BrowserModel
    let isCurrent: Bool
    /// 取り出せるボリュームなら行の右端にイジェクトボタンを出す
    var onEject: (() -> Void)? = nil
    @ViewBuilder let menu: () -> Menu
    @ViewState private var targeted = false

    var body: some View {
        HStack(spacing: 4) {
            Label {
                Text(FileManager.default.displayName(atPath: url.path))
                    .foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let onEject {
                Button(action: onEject) {
                    Image(systemName: "eject.fill").font(.system(size: 10)).foregroundStyle(Theme.mutedControl)
                }
                .buttonStyle(.plain)
                .help(localized("sidebar.eject", FileManager.default.displayName(atPath: url.path)))
            }
        }
        .frame(height: SidebarView.rowHeight)
        .contentShape(Rectangle())
        .padding(.horizontal, 6)
        .background(targeted ? Theme.dropTarget : isCurrent ? Theme.selected : .clear, in: .rect(cornerRadius: 5))
        .onTapGesture {
            model.go(to: url)
            model.requestFocus()
        }
        .contextMenu { menu() }
        .fileDrop(model: model, into: url, isTargeted: $targeted)
    }
}

/// 「共有」のサーバ。クリックで、接続済みならその共有へ移り、まだなら接続する（認証と共有の選択は OS が出す）
private struct ServerRow: View {
    let server: NetworkServer
    let model: BrowserModel
    @ViewState private var connecting = false

    var body: some View {
        HStack(spacing: 4) {
            Label {
                Text(server.name).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
            } icon: {
                Image(nsImage: Self.icon).resizable().frame(width: 16, height: 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if connecting { ProgressView().controlSize(.mini) }
        }
        .frame(height: SidebarView.rowHeight)
        .contentShape(Rectangle())
        .padding(.horizontal, 6)
        .onTapGesture {
            if let volume = server.mountedVolume() { open(volume) } else { connect() }
        }
        .contextMenu {
            Button(localized("sidebar.connectShare")) { connect() }
            Divider()
            Button(localized("menu.removeSidebar")) { NetworkServers.shared.hide(server) }
        }
        .help(server.name)
    }

    private static let icon = NSImage(named: NSImage.networkName) ?? NSImage()

    private func open(_ url: URL) {
        model.go(to: url)
        model.requestFocus()
    }

    private func connect() {
        guard !connecting else { return }
        connecting = true
        ServerConnection.shared.mount(server.address, remember: false) { message, mounted in
            connecting = false
            if let message {
                // 利用者が自分で取り消したときは何も出さない
                guard message != localized("server.cancelled") else { return }
                let alert = NSAlert()
                alert.messageText = localized("sidebar.connectFailed", server.name)
                alert.informativeText = message
                alert.runModal()
            } else if let volume = mounted ?? server.mountedVolume() {
                open(volume)
            }
        }
    }
}
