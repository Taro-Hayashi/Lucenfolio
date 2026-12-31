import AppKit
import Observation

/// ペインは常に1枚以上のタブを持つ。移動時も同じ BrowserModel を引き継ぐ。
@MainActor
@Observable
final class PaneState: Identifiable {
    let id = UUID()
    private(set) var tabs: [BrowserModel]
    private(set) var selectedIndex = 0
    var selected: BrowserModel { tabs[selectedIndex] }
    private weak var window: WindowState?

    init(start: URL, window: WindowState) {
        self.window = window
        tabs = [BrowserModel(start: start)]
        wire(tabs[0])
    }

    func newTab(at url: URL? = nil) {
        insert(BrowserModel(start: url ?? selected.current), at: selectedIndex + 1)
        window?.activate(self)
    }

    func insert(_ model: BrowserModel, at index: Int) {
        wire(model)
        tabs.insert(model, at: index)
        selectedIndex = index
    }

    /// 最後の1枚の扱いは WindowState で決める。
    func removeTab(at index: Int) {
        precondition(tabs.count > 1)
        if selectedIndex >= index, selectedIndex > 0 { selectedIndex -= 1 }
        tabs.remove(at: index)
    }

    func closeOtherTabs(than model: BrowserModel) {
        guard tabs.contains(where: { $0 === model }) else { return }
        selectedIndex = 0
        tabs = [model]
        window?.activate(self)
    }

    func select(_ model: BrowserModel) {
        if let index = tabs.firstIndex(where: { $0 === model }) {
            selectedIndex = index
            window?.activate(self)
        }
    }

    func selectNext() { selectedIndex = (selectedIndex + 1) % tabs.count }
    func selectPrevious() { selectedIndex = (selectedIndex - 1 + tabs.count) % tabs.count }

    private func wire(_ model: BrowserModel) {
        model.openInNewTab = { [weak self] url in self?.newTab(at: url) }
    }
}
