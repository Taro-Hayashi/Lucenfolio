import SwiftUI
import UniformTypeIdentifiers

/// ファイルのドロップ先。file URL のほか、写真.app やメールなどの file promise
/// （落とした先で初めてファイルを書き出す形式）も受ける。
/// SwiftUI の dropDestination(for: URL.self) は promise を URL として読もうとして失敗するので、
/// onDrop で種類だけ合わせ、中身はドロップの瞬間にドラッグ用ペーストボードから直接読む
struct FileDrop: ViewModifier {
    let model: BrowserModel
    let folder: URL
    var targeted: Binding<Bool>? = nil

    /// file URL と、NSFilePromiseReceiver が読める promise の種類
    private static let types: [UTType] = [.fileURL]
        + NSFilePromiseReceiver.readableDraggedTypes.map { UTType(importedAs: $0) }

    func body(content: Content) -> some View {
        content.onDrop(of: Self.types, isTargeted: targeted) { _ in model.dropFromDragPasteboard(into: folder) }
    }
}

extension View {
    func fileDrop(model: BrowserModel, into folder: URL, isTargeted targeted: Binding<Bool>? = nil) -> some View {
        modifier(FileDrop(model: model, folder: folder, targeted: targeted))
    }
}
