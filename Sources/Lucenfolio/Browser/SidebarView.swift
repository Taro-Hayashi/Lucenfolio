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

    /// 行の高さ。ドラッグでの並べ替えは行の高さを単位に移動先を決める
    static let rowHeight: CGFloat = 22
    private static let spacing: CGFloat = 2

    private enum Section { case favorites, volumes }
    private struct Drag { let section: Section; let index: Int; var offset: CGFloat }

    var body: some View {
        // List(.sidebar) は独自の背景を持つため、ScrollView で組んで本体と同じ透け方にする
        ScrollView {
            VStack(alignment: .leading, spacing: Self.spacing) {
                header(localized("sidebar.favorites")).modifier(AddFavoriteDrop(store: store, targeted: $addTargeted))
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
                Color.clear.frame(height: 10).contentShape(Rectangle())
                    .modifier(AddFavoriteDrop(store: store, targeted: $addTargeted))
                header(localized("sidebar.locations")).contextMenu { volumeMenu }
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
            }
            .padding(8)
        }
        .background(Theme.sidebar)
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

    private func header(_ title: String) -> some View {
        Text(title).font(.caption.bold()).foregroundStyle(Theme.muted)
            .padding(.leading, 6).padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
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
    private func reorder(_ section: Section, index: Int, count: Int) -> some ViewModifier {
        Reorder(section: section, index: index, count: count, drag: $drag) { from, to in
            switch section {
            case .favorites: store.moveFavorite(from: from, to: to)
            case .volumes: store.moveVolume(from: from, to: to)
            }
        }
    }

    private struct Reorder: ViewModifier {
        let section: Section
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
