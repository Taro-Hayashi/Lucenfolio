import SwiftUI

/// ペインの下端に、表示中のフォルダの項目数とドライブの空き容量を出す
struct StatusBarView: View {
    let model: BrowserModel
    @ViewState private var capacity: VolumeCapacity?

    private struct Request: Equatable {
        let folder: URL
        let revision: Int
    }

    var body: some View {
        Text(text)
            .font(.system(size: NSFont.smallSystemFontSize)).monospacedDigit()
            .foregroundStyle(Theme.muted)
            .lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .overlay(alignment: .top) { Theme.border.frame(height: 1) }
            // ファイルの増減でも空き容量を読み直す。ネットワークドライブは応答が遅いことがあるので別スレッドで読む
            .task(id: Request(folder: model.currentFolder, revision: model.revision)) {
                let path = model.currentFolder.path
                let value = await Task.detached { VolumeCapacity(path: path) }.value
                if !Task.isCancelled { capacity = value }
            }
    }

    private var text: String {
        let count = localized(model.itemCount == 1 ? "status.item" : "status.items", model.itemCount)
        guard let capacity else { return count }
        return count + localized("info.separator")
            + localized("status.capacity", localizedByteCount(capacity.available), localizedByteCount(capacity.total))
    }
}

struct VolumeCapacity: Equatable, Sendable {
    let total: Int64
    let available: Int64

    init?(path: String) {
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0 else { return nil }
        self.total = Int64(total)
        // Finder と同じく削除可能な領域も空きに含める。ネットワークなど対応しないボリュームは 0 になるので通常の値を使う
        let important = values.volumeAvailableCapacityForImportantUsage ?? 0
        available = important > 0 ? important : Int64(values.volumeAvailableCapacity ?? 0)
    }
}
