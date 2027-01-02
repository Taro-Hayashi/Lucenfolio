import SwiftUI

/// サイドバー＋（タブ列＋本体）。クリックで活性ペインになる
struct PaneView: View {
    let pane: PaneState
    let window: WindowState
    var showsSidebar = true

    private var isActive: Bool { window.activePane === pane }

    var body: some View {
        BrowserContentView(model: pane.selected, isActive: isActive, showsSidebar: showsSidebar, window: window) {
            TabBarView(pane: pane, window: window)
        } onActivate: {
            window.activate(pane)
        }
        // サイドバーやタブ列、空き領域のクリックでも活性化する
        .simultaneousGesture(TapGesture().onEnded { window.activate(pane) })
        // タブ列がないペインにも、別ペインからタブを移せるようにする。
        .dropDestination(for: TabDrag.self) { tabs, _ in
            guard pane.tabs.count == 1, let tab = tabs.first, tab.id != pane.selected.id else { return false }
            return window.moveTab(tab.id, to: pane, at: 1)
        }
    }
}
