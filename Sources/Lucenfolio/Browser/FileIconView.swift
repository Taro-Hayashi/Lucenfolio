import SwiftUI

struct FileIconView: View {
    @Bindable var model: BrowserModel
    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 12)]
    /// ドラッグでの複数選択
    @ViewState private var band = RubberBand()
    /// 見えているセルの位置（ラバーバンド選択の判定用）
    @ViewState private var frames: [FileItem.ID: CGRect] = [:]

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(model.items) { item in
                            cell(item)
                                .background(GeometryReader { cell in
                                    Color.clear.preference(key: ItemFrameKey.self, value: [item.id: cell.frame(in: .named(Self.space))])
                                })
                        }
                    }
                    .scrollTargetLayout()
                    .padding(12)
                    // 中身が短いときは表示領域まで埋める（余白のクリックで選択解除、ドラッグでラバーバンド選択）
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .top)
                    .coordinateSpace(name: Self.space)
                    .onPreferenceChange(ItemFrameKey.self) { frames = $0 }
                    .background(RubberBandView(band: band, model: model))
                    .overlay { RubberBandOverlay(band: band) }
                }
                .scrollPosition(id: $model.scrollAnchor, anchor: .top)
                .onChange(of: model.revealRequest) {
                    if let id = model.revealed { proxy.scrollTo(id) }
                }
            }
            .onChange(of: geo.size.width, initial: true) { _, width in model.gridColumns = Self.columnCount(in: width) }
        }
        .contextMenu { BackgroundMenu(model: model) }
        .onAppear {
            // ラバーバンドが重なる判定もサムネイルと名前の矩形で行う
            band.hits = { rect in
                Set(model.items.filter { item in
                    guard let frame = frames[item.id] else { return false }
                    return Self.hitRect(for: item).offsetBy(dx: frame.minX, dy: frame.minY).intersects(rect)
                }.map(\.id))
            }
        }
    }

    /// セル内でサムネイルと名前が占める矩形（セルの左上基準）。パディング 4、幅 96、サムネイル 56、間隔 4
    static func hitRect(for item: FileItem) -> CGRect {
        let thumb = CGRect(x: 4 + 20, y: 4, width: 56, height: 56)
        let font = NSFont.preferredFont(forTextStyle: .caption1)
        let textWidth = min(ceil((item.name as NSString).size(withAttributes: [.font: font]).width) + 8, 96)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let label = CGRect(x: 4 + (96 - textWidth) / 2, y: 4 + 56 + 4, width: textWidth, height: lineHeight)
        return thumb.union(label)
    }

    /// 1 行に並ぶ数（最小幅 96、間隔 12、左右の余白 12）
    static func columnCount(in width: CGFloat) -> Int { max(Int((width - 12 * 2 + 12) / (96 + 12)), 1) }

    private static let space = "iconGrid"

    private func cell(_ item: FileItem) -> some View {
        let selected = model.selection.contains(item.id)
        return VStack(spacing: 4) {
            ThumbnailView(item: item, size: 56)
            ItemNameView(item: item, model: model)
                .font(.caption)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4)
                .foregroundStyle(Theme.text)
        }
        .frame(width: 96)
        .padding(4)
        .background(selected ? Theme.selected : .clear, in: .rect(cornerRadius: 6))
        .contentShape(Rectangle())
        // 名前の文字はサムネイル（56）と間隔（4）の下。選択済みの項目のここをもう一度クリックすると名前変更。
        // 当たり判定はサムネイルと名前だけにし、セルの余白は Finder と同じく背景として扱う
        .modifier(ItemInteraction(item: item, model: model, rename: 4...100, renameVertical: (4 + 56 + 4)...200,
                                  grabRect: Self.hitRect(for: item), band: band))
        .contextMenu {
            SelectionMenu(target: selected ? nil : [item.id], model: model)
        }
    }
}
