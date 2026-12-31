import AppKit

/// リスト表示の列
enum Column: String, Codable, CaseIterable, Identifiable {
    case name, modified, size, kind

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: "名前"
        case .modified: "変更日"
        case .size: "サイズ"
        case .kind: "種類"
        }
    }

    var sortKey: SortKey {
        switch self {
        case .name: .name
        case .modified: .modified
        case .size: .size
        case .kind: .kind
        }
    }

    var defaultWidth: CGFloat {
        switch self {
        case .name: 0
        case .modified: 110
        case .size: 80
        case .kind: 150
        }
    }

    /// 列の最小幅。変更日は YYYY/MM/DD が潰れない幅にし、サイズもそれに合わせる
    var minWidth: CGFloat {
        switch self {
        case .modified, .size: Self.dateWidth
        default: ColumnLayout.minWidth
        }
    }

    /// 行の文字サイズで YYYY/MM/DD を描いたときの幅（セルの左右の余白 6 を含む）
    private static let dateWidth: CGFloat = {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        return ceil(("0000/00/00" as NSString).size(withAttributes: [.font: font]).width) + 12
    }()

    /// 名前の列は残りの幅をすべて使う
    var isFlexible: Bool { self == .name }
    /// 右寄せで表示する列
    var trailing: Bool { self == .size }
}

/// 列の並び順・幅・表示/非表示（UserDefaults に保存）
struct ColumnLayout: Codable, Equatable {
    var order = Column.allCases
    var widths: [Column: CGFloat] = [:]
    var hidden: Set<Column> = []

    static let minWidth: CGFloat = 50
    static let maxWidth: CGFloat = 600
    /// 名前の列に最低限残す幅
    static let minNameWidth: CGFloat = 160

    func width(of column: Column) -> CGFloat { max(widths[column] ?? column.defaultWidth, column.minWidth) }

    mutating func setWidth(_ width: CGFloat, of column: Column) {
        widths[column] = min(max(width, column.minWidth), Self.maxWidth)
    }

    func isVisible(_ column: Column) -> Bool { !hidden.contains(column) }

    mutating func toggle(_ column: Column) {
        guard !column.isFlexible else { return }
        if hidden.contains(column) { hidden.remove(column) } else { hidden.insert(column) }
    }

    /// column を before の前（nil なら末尾）へ動かす
    mutating func move(_ column: Column, before: Column?) {
        order.removeAll { $0 == column }
        if let before, let index = order.firstIndex(of: before) {
            order.insert(column, at: index)
        } else {
            order.append(column)
        }
    }

    /// 表示する列。幅が足りないときは後ろの固定幅の列から隠す
    func visibleColumns(in totalWidth: CGFloat) -> [Column] {
        var columns = order.filter(isVisible)
        var fixed = columns.filter { !$0.isFlexible }.map(width(of:)).reduce(0, +)
        while fixed + Self.minNameWidth > totalWidth, let last = columns.lastIndex(where: { !$0.isFlexible }) {
            fixed -= width(of: columns[last])
            columns.remove(at: last)
        }
        return columns
    }

    static func load() -> ColumnLayout {
        guard let data = UserDefaults.standard.data(forKey: SettingsKey.columns),
              var layout = try? JSONDecoder().decode(ColumnLayout.self, from: data) else { return ColumnLayout() }
        // 新しく増えた列があれば末尾に足す
        for column in Column.allCases where !layout.order.contains(column) { layout.order.append(column) }
        return layout
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: SettingsKey.columns)
    }
}
