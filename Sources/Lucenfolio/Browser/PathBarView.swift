import SwiftUI

/// パスバーの位置。上ならタブバーの下、下ならペインの下端
enum PathBarPosition: String, CaseIterable, Identifiable {
    case top, bottom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .top: localized("path.top")
        case .bottom: localized("path.bottom")
        }
    }
}

/// Finder のパスバー。表示中のフォルダまでの経路をアイコンと名前で並べ、クリックでそのフォルダへ移る。フォルダへのドロップもできる
struct PathBarView: View {
    let model: BrowserModel
    let position: PathBarPosition

    /// 経路の 1 段。url が nil なら iCloud Drive の仮想フォルダ
    private struct Segment: Identifiable {
        let url: URL?
        let name: String
        let icon: NSImage
        var id: String { url?.path ?? "icloud" }
    }

    var body: some View {
        // 収まらないときは、表示中のフォルダがある末尾を見せる
        ViewThatFits(in: .horizontal) {
            path.frame(maxWidth: .infinity, alignment: .leading)
            ScrollView(.horizontal) { path }
                .scrollIndicators(.never)
                .defaultScrollAnchor(.trailing)
                .id(model.current)
        }
        .frame(height: 22)
        .overlay(alignment: position == .top ? .bottom : .top) { Theme.border.frame(height: 1) }
    }

    private var path: some View {
        HStack(spacing: 4) {
            let segments = segments
            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                PathSegmentView(segment: segment.name, icon: segment.icon, model: model, url: segment.url)
                if index < segments.count - 1 {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.mutedControl)
                }
            }
        }
        .fixedSize()
        .padding(.horizontal, 8)
    }

    /// 表示中のフォルダまでの経路。起動ディスクは「Macintosh HD」から、ほかのボリュームはそのボリュームから、
    /// iCloud の中は「iCloud Drive」から始める（Finder と同じ）
    private var segments: [Segment] {
        let icloud = Segment(url: nil, name: ICloudDrive.title, icon: NSWorkspace.shared.icon(forFile: ICloudDrive.cloudDocs.path))
        if model.isVirtual { return [icloud] }
        var chain: [URL] = []
        var url = model.current.standardizedFileURL
        var prefix: [Segment] = []
        while true {
            chain.insert(url, at: 0)
            if ICloudDrive.isTopLevel(url) { prefix = [icloud]; break }
            if url.path == "/" { break }
            // /Volumes/X はボリューム X を根にする
            if url.deletingLastPathComponent().path == "/Volumes" { break }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        let fm = FileManager.default
        return prefix + chain.map { Segment(url: $0, name: fm.displayName(atPath: $0.path), icon: NSWorkspace.shared.icon(forFile: $0.path)) }
    }
}

private struct PathSegmentView: View {
    let segment: String
    let icon: NSImage
    let model: BrowserModel
    let url: URL?
    @ViewState private var targeted = false

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: icon).resizable().frame(width: 16, height: 16)
            // Finder のパスバーと同じスモールシステムフォント（11pt）
            Text(segment).font(.system(size: NSFont.smallSystemFontSize)).foregroundStyle(Theme.text).lineLimit(1)
        }
        .padding(.horizontal, 4).padding(.vertical, 1)
        .background(targeted ? Theme.dropTarget : .clear, in: .rect(cornerRadius: 4))
        .contentShape(Rectangle())
        .onTapGesture { model.go(to: url ?? ICloudDrive.root) }
        .fileDrop(model: model, into: url ?? ICloudDrive.cloudDocs, isTargeted: $targeted)
    }
}
