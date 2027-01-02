import Carbon.HIToolbox
import Quartz

/// スペースキーで選択項目を Quick Look 表示する。表示中は矢印キーで前後の項目へ移り、選択の変更にも追従する
@MainActor
final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLook()
    private var urls: [URL] = []
    private weak var model: BrowserModel?

    func toggle(_ model: BrowserModel) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
            return
        }
        guard !model.selectedURLs.isEmpty else { return }
        self.model = model
        urls = model.selectedURLs
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    /// 選択が変わったら表示中のものを差し替える（選択がなくなったときは最後の表示を残す）
    func selectionChanged(in model: BrowserModel) {
        guard QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible,
              self.model === model else { return }
        let selected = model.selectedURLs
        guard !selected.isEmpty, selected != urls else { return }
        urls = selected
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }

    /// 矢印キーに応じて元の一覧の選択を動かす。扱わないキーは false
    func handleKey(_ keyCode: Int) -> Bool {
        guard let model else { return false }
        switch keyCode {
        // 複数選択中の ←→ は、選択した項目の中を移るパネル標準の動作に任せる
        case kVK_LeftArrow where urls.count == 1: model.moveSelection(.left)
        case kVK_RightArrow where urls.count == 1: model.moveSelection(.right)
        case kVK_UpArrow: model.moveSelection(.up)
        case kVK_DownArrow: model.moveSelection(.down)
        default: return false
        }
        selectionChanged(in: model)
        return true
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        MainActor.assumeIsolated {
            guard event.type == .keyDown,
                  event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
            return handleKey(Int(event.keyCode))
        }
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { urls[index] as NSURL }
    }
}
