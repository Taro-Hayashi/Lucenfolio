import SwiftUI

/// Finder風のリスト表示。Table は仕切り線や選択色を変えられないため自前で描く。
/// 列はヘッダのドラッグで並べ替え、列境界のドラッグで幅を変え、ヘッダの右クリックで表示を切り替える。
struct FileListView: View {
    @Bindable var model: BrowserModel

    /// 行の左右の余白（ヘッダと行で揃える）。右端はスクロールバーが重なるだけなので、文字がその下まで届くように小さくする
    static let inset: CGFloat = 10
    static let trailingInset: CGFloat = 2
    /// 行を包む NSScrollView と、スクロールバーの設定（自前スクロールバーの接続先と表示条件）
    @ViewState private var scrollBox = ScrollViewBox()
    /// ヘッダの高さ（自前スクロールバーをヘッダの下から出すため）
    @ViewState private var headerHeight: CGFloat = 0
    /// ドラッグでの複数選択
    @ViewState private var band = RubberBand()
    var body: some View {
        GeometryReader { geo in
            // スクロールバーは重ねて表示するので、行もヘッダも領域の幅いっぱいに組む
            let width = geo.size.width - (Self.inset + 6) - (Self.trailingInset + 6)
            let columns = model.columns.visibleColumns(in: width)
            VStack(spacing: 0) {
                ColumnHeader(model: model, columns: columns, totalWidth: width)
                    .background(GeometryReader { header in
                        Color.clear
                            .onAppear { headerHeight = header.size.height }
                            .onChange(of: header.size.height) { _, height in headerHeight = height }
                    })
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.items) { item in
                                FileRow(item: item, model: model, columns: columns, width: width, band: band)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                        // 中身が短いときは表示領域まで埋める（余計にスクロールできないようにしつつ、余白のクリックで選択解除）
                        .frame(minWidth: geo.size.width, maxWidth: geo.size.width, minHeight: max(geo.size.height - headerHeight, 0), alignment: .top)
                        // 余白のクリックで選択解除、ドラッグでラバーバンド選択
                        .background(RubberBandView(band: band, model: model))
                        .overlay { RubberBandOverlay(band: band) }
                        .background(ScrollViewProbe(box: scrollBox))
                        .onAppear { band.hits = { rowsHit(by: $0) } }
                    }
                    .scrollPosition(id: $model.scrollAnchor, anchor: .top)
                    // SwiftUI にはスクロールバーなしで幅いっぱいに組ませ、AppKit 側で重ねて表示するスクロールバーだけを足す。
                    // システム設定が「常に表示」でも Finder のように重なり、スクロールバーで列の位置がずれない
                    .scrollIndicators(.hidden)
                    // 「常に表示」の設定なら、幅を取らない自前のスクロールバーを右端に重ねて常時出す（列の位置は変わらない）
                    // 行以外の場所の右クリック（行は自分のメニューを出す）
                    .contextMenu { BackgroundMenu(model: model) }
                    .onChange(of: model.revealRequest) {
                        if let id = model.revealed { proxy.scrollTo(id) }
                    }
                }
            }
            // 幅を取らない半透明の自前スクロールバーを右端に重ねる（列の位置は変わらない）。
            // システム設定が「常に表示」なら常時、「スクロール時」ならスクロール中とマウスを乗せた間だけ出す。
            // ScrollView 自身は標準のスクロールバーの幅ぶん右へはみ出して組まれるので、領域の大きさに固定した枠に重ねる
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .overlay(alignment: .trailing) {
                if scrollBox.ready, let scrollView = scrollBox.scrollView {
                    OverlayScrollerView(scrollView: scrollView, autoHides: scrollBox.autoHides)
                        .frame(width: NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay))
                        .padding(.top, headerHeight)
                }
            }
        }
    }
}

extension FileListView {
    /// 行の高さ（Finder のリスト表示と同じ）
    static let rowHeight: CGFloat = 20

    /// 四角に重なる行。行は上から詰めて並び、高さが一定なので番号で求める
    private func rowsHit(by rect: CGRect) -> Set<FileItem.ID> {
        let items = model.items
        guard !items.isEmpty, rect.maxY > 0 else { return [] }
        let first = max(Int(rect.minY / Self.rowHeight), 0)
        let last = min(Int(rect.maxY / Self.rowHeight), items.count - 1)
        guard first <= last else { return [] }
        return Set(items[first...last].map(\.id))
    }
}

/// ヘッダと行でセルの幅と寄せを揃える
private struct ColumnCell: ViewModifier {
    let column: Column
    let width: CGFloat

    func body(content: Content) -> some View {
        if column.isFlexible {
            content.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            content.frame(width: width, alignment: column.trailing ? .trailing : .leading)
        }
    }
}

private struct ColumnHeader: View {
    let model: BrowserModel
    let columns: [Column]
    let totalWidth: CGFloat
    @ViewState private var dragging: Column?
    @ViewState private var dragOffset: CGFloat = 0
    @ViewState private var resizing: Resizing?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(columns) { column in
                label(column)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, alignment: column.trailing ? .trailing : .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { model.sort(by: column.sortKey) }
                    .gesture(reorderGesture(column))
                    .modifier(ColumnCell(column: column, width: model.columns.width(of: column)))
                    .offset(x: dragging == column ? dragOffset : 0)
                    .zIndex(dragging == column ? 1 : 0)
            }
        }
        .frame(width: totalWidth, alignment: .leading)
        // 列の境界ごとに幅変更のつまみを置く（境界がマウスに追従する）
        .overlay(alignment: .leading) {
            ZStack(alignment: .leading) {
                ForEach(boundaries.dropLast()) { boundary in
                    resizeHandle(at: boundary.id).offset(x: boundary.x - 4.5)
                }
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.muted)
        .padding(.leading, FileListView.inset + 6)
        .padding(.trailing, FileListView.trailingInset + 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Theme.border.frame(height: 1) }
        // つまみや列は動かしている最中に自分も動くので、ドラッグ量はヘッダ全体の座標系で測る
        .coordinateSpace(name: Self.space)
        .contextMenu { columnMenu }
    }

    private static let space = "columnHeader"

    private func label(_ column: Column) -> some View {
        HStack(spacing: 3) {
            Text(column.title)
            if model.sortKey == column.sortKey {
                Image(systemName: model.ascending ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Theme.mutedControl)
            }
        }
    }

    private var fixedWidth: CGFloat {
        columns.filter { !$0.isFlexible }.map(model.columns.width(of:)).reduce(0, +)
    }

    /// 表示中の各列の実際の幅（名前の列は残り全部）
    private var columnWidths: [CGFloat] {
        let fixed = fixedWidth
        return columns.map { $0.isFlexible ? max(totalWidth - fixed, 0) : model.columns.width(of: $0) }
    }

    /// 列の境界（id 番目の列の右端）の x 座標
    private struct Boundary: Identifiable { let id: Int; let x: CGFloat }

    private var boundaries: [Boundary] {
        var x: CGFloat = 0
        return columnWidths.enumerated().map { index, width in
            x += width
            return Boundary(id: index, x: x)
        }
    }

    /// ヘッダをドラッグして列を並べ替える。離した位置の中心より左にある列の後ろへ移す。
    private func reorderGesture(_ column: Column) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { value in
                dragging = column
                dragOffset = value.translation.width
            }
            .onEnded { value in
                defer { dragging = nil; dragOffset = 0 }
                guard let from = columns.firstIndex(of: column) else { return }
                let widths = columnWidths
                var starts: [CGFloat] = []
                var x: CGFloat = 0
                for width in widths { starts.append(x); x += width }
                let center = starts[from] + widths[from] / 2 + value.translation.width
                let before = columns.indices.first { index in
                    columns[index] != column && starts[index] + widths[index] / 2 > center
                }.map { columns[$0] }
                model.columns.move(column, before: before)
            }
    }

    /// ドラッグ開始時点の、幅を変える列と、その分を吸収する列の幅
    private struct Resizing {
        /// 境界の左の列（幅が変わる）
        let left: Column
        let leftBase: CGFloat
        /// 右端の列（左の列が伸びた分だけ縮む）。名前の列が吸収するときは nil
        let absorber: Column?
        let absorberBase: CGFloat
        /// 名前の列の幅（最小幅を割らないための基準）
        let nameBase: CGFloat
    }

    /// 境界をドラッグして左の列の幅を変える（Finder と同じ）。右側の列は幅を保ったまま境界と一緒に動く。
    /// 横スクロールを出さないために、名前の列が右側にあればそれが、なければ右端の列が伸び縮みを吸収する。
    private func resizeHandle(at index: Int) -> some View {
        Theme.mutedControl.opacity(0.5).frame(width: 1, height: 14)
            .frame(width: 9)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.set() } else if resizing == nil { NSCursor.arrow.set() }
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        let r = resizing ?? {
                            let left = columns[index]
                            let nameIndex = columns.firstIndex(where: \.isFlexible)
                            let absorber: Column? = (nameIndex.map { $0 > index } ?? false) ? nil : columns.last
                            return Resizing(
                                left: left, leftBase: model.columns.width(of: left),
                                absorber: absorber, absorberBase: absorber.map(model.columns.width(of:)) ?? 0,
                                nameBase: nameIndex.map { columnWidths[$0] } ?? 0)
                        }()
                        resizing = r
                        // 左の列と吸収する列がそれぞれ最小・最大幅に収まる範囲に移動量を制限する
                        var lower = -CGFloat.infinity, upper = CGFloat.infinity
                        if r.left.isFlexible {
                            lower = max(lower, ColumnLayout.minNameWidth - r.nameBase)
                        } else {
                            lower = max(lower, r.left.minWidth - r.leftBase)
                            upper = min(upper, ColumnLayout.maxWidth - r.leftBase)
                        }
                        if let absorber = r.absorber {
                            upper = min(upper, r.absorberBase - absorber.minWidth)
                            lower = max(lower, r.absorberBase - ColumnLayout.maxWidth)
                        } else {
                            upper = min(upper, r.nameBase - ColumnLayout.minNameWidth)
                        }
                        let dx = min(max(value.translation.width, lower), upper)
                        if !r.left.isFlexible { model.columns.setWidth(r.leftBase + dx, of: r.left) }
                        if let absorber = r.absorber { model.columns.setWidth(r.absorberBase - dx, of: absorber) }
                    }
                    .onEnded { _ in resizing = nil; NSCursor.arrow.set() }
            )
    }

    @ViewBuilder private var columnMenu: some View {
        ForEach(Column.allCases.filter { !$0.isFlexible }) { column in
            Toggle(column.title, isOn: Binding(
                get: { model.columns.isVisible(column) },
                set: { _ in model.columns.toggle(column) }))
        }
        Divider()
        Button(localized("menu.resetColumns")) { model.columns = ColumnLayout() }
    }
}

private struct FileRow: View {
    let item: FileItem
    let model: BrowserModel
    let columns: [Column]
    /// 行の中身の幅（名前の列の幅を求めるため）
    let width: CGFloat
    let band: RubberBand

    var body: some View {
        let selected = model.selection.contains(item.id)
        let odd = (model.rowIndex[item.id] ?? 0) % 2 == 1
        HStack(spacing: 0) {
            ForEach(columns) { column in
                cell(column)
                    .padding(.horizontal, 6)
                    .modifier(ColumnCell(column: column, width: model.columns.width(of: column)))
            }
        }
        .lineLimit(1)
        .foregroundStyle(Theme.muted)
        .padding(.leading, FileListView.inset)
        .padding(.trailing, FileListView.trailingInset)
        .frame(height: FileListView.rowHeight)
        .background(selected ? Theme.selected : odd ? Theme.stripe : .clear, in: .rect(cornerRadius: 5))
        .contentShape(Rectangle())
        .modifier(ItemInteraction(item: item, model: model, disclosure: disclosureRange, grab: nameRange,
                                  rename: nameTextRange, band: band))
        .contextMenu { SelectionMenu(target: selected ? nil : [item.id], model: model) }
    }

    /// 階層 1 段ぶんの字下げ
    static let indent: CGFloat = 16

    /// 展開用の三角の左右の範囲（行の座標）。クリックすると選択ではなく展開になる。名前の列が先頭にあるときだけ
    private var disclosureRange: ClosedRange<CGFloat>? {
        guard item.isBrowsable, columns.first == .name else { return nil }
        let start = FileListView.inset + 3 + CGFloat(model.depth[item.id] ?? 0) * Self.indent
        return start...(start + 18)
    }

    /// 名前の列のうちアイコンと名前の文字が占める左右の範囲（行の座標）。Finder と同じく、ここから始めたドラッグだけが項目を運び、
    /// 名前の列でもその右の空いた部分からならラバーバンド選択になる
    private var nameRange: ClosedRange<CGFloat>? {
        guard let (iconStart, textEnd, columnEnd) = nameBounds else { return nil }
        return iconStart...min(max(textEnd, iconStart), columnEnd - 6)
    }

    /// 名前の文字だけが占める左右の範囲。Finder と同じく、選択済みの項目のここをもう一度クリックすると名前変更になる
    private var nameTextRange: ClosedRange<CGFloat>? {
        guard let (iconStart, textEnd, columnEnd) = nameBounds else { return nil }
        let textStart = iconStart + 16 + 6
        return textStart...min(max(textEnd, textStart), columnEnd - 6)
    }

    /// 名前の列のアイコンの左端、名前の文字の右端、列の右端（行の座標）
    private var nameBounds: (iconStart: CGFloat, textEnd: CGFloat, columnEnd: CGFloat)? {
        guard let index = columns.firstIndex(of: .name) else { return nil }
        let before = columns[..<index].reduce(0) { $0 + model.columns.width(of: $1) }
        let fixed = columns.filter { !$0.isFlexible }.reduce(0) { $0 + model.columns.width(of: $1) }
        let columnStart = FileListView.inset + before
        let columnEnd = columnStart + max(width - fixed, 0)
        // セルの余白 6、三角 12、間隔 6 のあとにアイコン、間隔 6 のあとに名前
        let iconStart = columnStart + 6 + CGFloat(model.depth[item.id] ?? 0) * Self.indent + 12 + 6
        let textEnd = iconStart + 16 + 6 + Self.textWidth(of: item.name)
        return (iconStart, textEnd, columnEnd)
    }

    /// 行と同じ文字サイズで描いたときの名前の幅
    private static func textWidth(of name: String) -> CGFloat {
        ceil((name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width)
    }

    @ViewBuilder private func cell(_ column: Column) -> some View {
        switch column {
        case .name:
            HStack(spacing: 6) {
                // 展開用の三角（クリックは行の上に重ねたボタンで受ける）
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.mutedControl)
                    .rotationEffect(.degrees(model.isExpanded(item) ? 90 : 0))
                    .frame(width: 12)
                    .opacity(item.isBrowsable ? 1 : 0)
                Image(nsImage: item.icon).resizable().frame(width: 16, height: 16)
                ItemNameView(item: item, model: model).foregroundStyle(Theme.text)
            }
            .padding(.leading, CGFloat(model.depth[item.id] ?? 0) * Self.indent)
        case .modified: Text(item.modifiedText)
        case .size: Text(item.sizeText)
        case .kind: Text(item.kind)
        }
    }
}

/// 行を包む NSScrollView への参照と、スクロールバーの設定。中身側の ScrollViewProbe が見つけて入れる
@Observable
private final class ScrollViewBox {
    /// 参照は弱いので、変化の通知用に ready を別に持つ
    weak var scrollView: NSScrollView? {
        didSet { ready = scrollView != nil }
    }
    var ready = false
    /// システム設定が「スクロール時に表示」で、バーをスクロール中だけ出すか（「常に表示」と、マウス接続時の「自動」は常時）。
    /// 起動直後は AppKit がまだ判定していないことがあるので、Probe が描画のたびに更新する
    var autoHides = true
}

/// 自分を含む NSScrollView を見つけて箱に入れ、標準のスクロールバーを外す（自前のものを SwiftUI 側で重ねる）。
/// SwiftUI や設定の変更で AppKit が戻すことがあるので、描画のたびに確かめる
private struct ScrollViewProbe: NSViewRepresentable {
    let box: ScrollViewBox
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.box = box; view.apply() }

    final class Probe: NSView {
        var box: ScrollViewBox?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            if observer == nil {
                observer = NotificationCenter.default.addObserver(
                    forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    // AppKit 側が設定を反映し終えてから読み直す
                    DispatchQueue.main.async { self?.apply() }
                }
            }
        }

        override func layout() {
            super.layout()
            apply()
        }

        func apply() {
            guard let scrollView = enclosingScrollView else { return }
            if box?.scrollView !== scrollView { box?.scrollView = scrollView }
            let autoHides = NSScroller.preferredScrollerStyle == .overlay
            if box?.autoHides != autoHides { box?.autoHides = autoHides }
            if scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = false }
        }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}

/// 自前スクロールバーを SwiftUI の上に重ねる（行より先にマウスを受ける）
private struct OverlayScrollerView: NSViewRepresentable {
    let scrollView: NSScrollView
    let autoHides: Bool
    func makeNSView(context: Context) -> OverlayScroller { OverlayScroller(frame: .zero) }
    func updateNSView(_ view: OverlayScroller, context: Context) {
        view.autoHides = autoHides
        view.attach(scrollView)
    }
}

/// 半透明の自前スクロールバー。溝は描かず、つまみだけを中身の上に重ねる。
/// autoHides ならスクロール中とマウスを乗せた間だけ出し、しばらくして消す
private final class OverlayScroller: NSScroller {
    private weak var scrollView: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    private var hideTimer: Timer?
    private var hovering = false
    var autoHides = true {
        didSet { if autoHides != oldValue { autoHides ? scheduleHide() : show() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        scrollerStyle = .overlay
        controlSize = .regular
        target = self
        action = #selector(scrolled)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        hideTimer?.invalidate()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; show() }
    override func mouseExited(with event: NSEvent) { hovering = false; scheduleHide() }

    /// 追従する NSScrollView をつなぐ（つなぎ直しにも対応）
    func attach(_ scrollView: NSScrollView) {
        guard scrollView !== self.scrollView else { sync(); return }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        self.scrollView = scrollView
        let center = NotificationCenter.default
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            // スクロールしたら見せる
            MainActor.assumeIsolated { self?.sync(); self?.show(); self?.scheduleHide() }
        })
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        })
        // フォルダを移って中身の高さが変わったときにも追従する
        if let document = scrollView.documentView {
            document.postsFrameChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            })
        }
        sync()
        if autoHides { alphaValue = 0 }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        sync()
    }

    /// つまみの大きさと位置を中身に合わせる。中身が収まるときは隠す
    private func sync() {
        guard let scrollView else { isHidden = true; return }
        let clip = scrollView.contentView.bounds
        let doc = scrollView.documentView?.frame.height ?? 0
        let range = doc - clip.height
        isHidden = range <= 0.5
        guard range > 0.5 else { return }
        knobProportion = clip.height / doc
        doubleValue = min(max(clip.origin.y / range, 0), 1)
        needsDisplay = true
    }

    private func show() {
        hideTimer?.invalidate()
        if alphaValue != 1 { alphaValue = 1 }
    }

    private func scheduleHide() {
        guard autoHides, !hovering else { return }
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.animator().alphaValue = 0 }
        }
    }

    @objc private func scrolled() {
        guard let scrollView else { return }
        let clip = scrollView.contentView.bounds
        let doc = scrollView.documentView?.frame.height ?? 0
        let range = max(doc - clip.height, 0)
        var y: CGFloat
        switch hitPart {
        case .decrementPage: y = clip.origin.y - clip.height
        case .incrementPage: y = clip.origin.y + clip.height
        case .decrementLine: y = clip.origin.y - 20
        case .incrementLine: y = clip.origin.y + 20
        default: y = doubleValue * range
        }
        y = min(max(y, 0), range)
        scrollView.contentView.scroll(to: NSPoint(x: clip.origin.x, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// 溝は描かず、つまみだけを描く（中身が透けて見える）
    override func draw(_ dirtyRect: NSRect) { drawKnob() }
    override var isOpaque: Bool { false }
}
