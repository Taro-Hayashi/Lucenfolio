import AppKit
import QuickLookThumbnailing
import SwiftUI

/// 生成済みのサムネイル。更新日時もキーに含め、ファイルが変わったら作り直す
private let thumbnailCache = NSCache<NSString, NSImage>()

/// Quick Look のサムネイルを表示する。生成中や非対応の形式では通常のアイコンを出す
struct ThumbnailView: View {
    let item: FileItem
    let size: CGFloat
    @Environment(\.displayScale) private var scale
    @ViewState private var thumbnail: NSImage?

    private var key: NSString {
        "\(item.url.path)|\(item.modified.timeIntervalSinceReferenceDate)|\(size)" as NSString
    }

    var body: some View {
        Image(nsImage: thumbnail ?? item.icon)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
            .task(id: key) { await load() }
    }

    private func load() async {
        // フォルダやアプリは通常のアイコンのほうが見分けやすい
        guard !item.isDirectory else { thumbnail = nil; return }
        let key = key
        let scale = scale
        if let cached = thumbnailCache.object(forKey: key) { thumbnail = cached; return }
        thumbnail = nil
        let request = QLThumbnailGenerator.Request(
            fileAt: item.url, size: CGSize(width: size, height: size),
            scale: scale, representationTypes: .thumbnail)
        let image: NSImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, err in
                    // nsImage は空（0×0）で返ることがあるため CGImage から作る
                    let image = rep.map {
                        NSImage(cgImage: $0.cgImage,
                                size: NSSize(width: CGFloat($0.cgImage.width) / scale,
                                             height: CGFloat($0.cgImage.height) / scale))
                    }
                    if image == nil { NSLog("Thumbnail failed: %@ %@", item.url.path, String(describing: err)) }
                    continuation.resume(returning: image)
                }
            }
        } onCancel: {
            // 画面外へスクロールしたセルの生成を取り消す
            QLThumbnailGenerator.shared.cancel(request)
        }
        guard !Task.isCancelled, let image else { return }
        thumbnailCache.setObject(image, forKey: key)
        thumbnail = image
    }
}
