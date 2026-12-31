import AppKit
import Observation

enum PaneLayout: String, CaseIterable, Identifiable {
    case single, vertical, horizontal
    var id: String { rawValue }
    var label: String {
        switch self {
        case .single: localized("pane.single")
        case .vertical: localized("pane.sideBySide")
        case .horizontal: localized("pane.stacked")
        }
    }
    var symbol: String {
        switch self {
        case .single: "rectangle"
        case .vertical: "rectangle.split.2x1"
        case .horizontal: "rectangle.split.1x2"
        }
    }
}

/// 1ウィンドウぶんの状態。ペイン（1つか2つ）と、操作の対象になる活性ペインを持つ
@MainActor
@Observable
final class WindowState {
    private(set) var layout: PaneLayout
    private(set) var panes: [PaneState] = []
    private let defaults: UserDefaults
    private(set) var isFullScreen = false
    @ObservationIgnored weak var hostWindow: NSWindow? {
        didSet {
            guard oldValue !== hostWindow else { return }
            isFullScreen = hostWindow?.styleMask.contains(.fullScreen) == true
            let center = NotificationCenter.default
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                if let oldValue { center.removeObserver(self, name: name, object: oldValue) }
                if let hostWindow {
                    center.addObserver(self, selector: #selector(fullScreenChanged(_:)), name: name, object: hostWindow)
                }
            }
        }
    }

    @objc private func fullScreenChanged(_ notification: Notification) {
        isFullScreen = notification.name == NSWindow.didEnterFullScreenNotification
    }

    private(set) var activeIndex = 0
    /// ペイン間の仕切りの位置（先頭ペインの大きさ）。0 なら半分
    var paneSplit: CGFloat = 0
    /// サイドバーの幅（全ペイン共通、保存する）
    var sidebarWidth: CGFloat {
        didSet { defaults.set(sidebarWidth, forKey: SettingsKey.sidebarWidth) }
    }

    /// 「サーバへ接続…」の入力欄を出す
    var showingConnectServer = false
    /// 「フォルダへ移動…」の入力欄を出す
    var showingGoToFolder = false

    var activePane: PaneState { panes[min(activeIndex, panes.count - 1)] }
    var activeModel: BrowserModel { activePane.selected }

    init(defaults: UserDefaults = .standard, start: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.defaults = defaults
        layout = defaults.string(forKey: SettingsKey.paneLayout).flatMap(PaneLayout.init) ?? .single
        let width = defaults.double(forKey: SettingsKey.sidebarWidth)
        sidebarWidth = width > 0 ? width : 190
        panes = [PaneState(start: start, window: self)]
        if layout != .single { panes.append(PaneState(start: start, window: self)) }
    }

    func setLayout(_ newLayout: PaneLayout) {
        guard newLayout != layout else { return }
        if newLayout == .single {
            // 「分割なし」では、左または上に表示中のタブだけを残す。
            let first = panes[0]
            first.closeOtherTabs(than: first.selected)
            keepOnly(first)
            return
        } else if panes.count < 2 {
            panes.append(PaneState(start: activeModel.current, window: self))
        }
        paneSplit = 0
        layout = newLayout
        defaults.set(newLayout.rawValue, forKey: SettingsKey.paneLayout)
    }

    func activate(_ pane: PaneState) {
        if let index = panes.firstIndex(where: { $0 === pane }) { activeIndex = index }
    }

    func activateOtherPane() {
        guard panes.count > 1 else { return }
        activeIndex = (activeIndex + 1) % panes.count
    }

    /// 挿入位置は移動前のタブの境界（0 は先頭、枚数と同じなら末尾）。
    @discardableResult
    func moveTab(_ id: UUID, to destination: PaneState, at index: Int) -> Bool {
        guard panes.contains(where: { $0 === destination }),
              (0...destination.tabs.count).contains(index),
              let source = panes.first(where: { $0.tabs.contains(where: { $0.id == id }) }),
              let from = source.tabs.firstIndex(where: { $0.id == id }) else { return false }

        let model = source.tabs[from]
        let target = source === destination && from < index ? index - 1 : index
        if source === destination && from == target {
            destination.select(model)
            return true
        }
        let removesPane = source.tabs.count == 1
        if !removesPane { source.removeTab(at: from) }
        destination.insert(model, at: target)
        if removesPane {
            keepOnly(destination)
        } else {
            activate(destination)
        }
        return true
    }

    func closeTabInActivePane() {
        closeTab(activeModel, in: activePane)
    }

    func closeTab(_ model: BrowserModel, in pane: PaneState) {
        guard let paneIndex = panes.firstIndex(where: { $0 === pane }),
              let index = pane.tabs.firstIndex(where: { $0 === model }) else { return }
        if pane.tabs.count > 1 {
            pane.removeTab(at: index)
        } else if panes.count > 1 {
            keepOnly(panes[1 - paneIndex])
        } else {
            hostWindow?.performClose(nil)
        }
    }

    private func keepOnly(_ pane: PaneState) {
        panes = [pane]
        activeIndex = 0
        paneSplit = 0
        layout = .single
        defaults.set(layout.rawValue, forKey: SettingsKey.paneLayout)
    }
}
