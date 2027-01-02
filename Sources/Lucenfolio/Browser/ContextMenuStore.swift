import Foundation
import Observation

/// 右クリックメニューの種類
enum MenuScope: String, CaseIterable, Identifiable {
    /// ファイルやフォルダの上
    case selection
    /// 何もないところ
    case background

    var id: String { rawValue }
    var label: String {
        switch self {
        case .selection: localized("settings.menuSelection")
        case .background: localized("settings.menuBackground")
        }
    }

    fileprivate var key: String {
        switch self {
        case .selection: SettingsKey.selectionMenu
        case .background: SettingsKey.backgroundMenu
        }
    }

    /// メニューに入れられる項目（区切り線は別に何本でも入れられる）
    var available: [MenuCommand] {
        switch self {
        case .selection: [.open, .openTab, .addSidebar, .quickLook, .trash, .undoTrash, .info, .rename, .compress,
                          .duplicate, .copy, .copyPath, .paste, .newFolder, .reveal]
        case .background: [.newFolder, .paste, .info, .sort, .showHidden, .reload, .copyPath, .reveal,
                           .undoTrash, .openTrash, .emptyTrash]
        }
    }

    var defaults: [MenuCommand] {
        switch self {
        case .selection: [.open, .openTab, .addSidebar, .quickLook, .divider, .trash, .divider,
                          .info, .rename, .compress, .duplicate, .copy, .reveal]
        case .background: [.newFolder, .paste, .info, .divider, .sort]
        }
    }
}

/// 右クリックメニューの項目。rawValue を保存するので変えない
enum MenuCommand: String {
    case open, openTab, addSidebar, quickLook, trash, info, rename, compress, duplicate
    case copy, copyPath, paste, newFolder, reveal, sort, showHidden, reload, divider
    case undoTrash, openTrash, emptyTrash

    var title: String {
        switch self {
        case .open: localized("menu.open")
        case .openTab: localized("menu.openTab")
        case .addSidebar: localized("menu.addSidebar")
        case .quickLook: "Quick Look"
        case .trash: localized("menu.trash")
        case .undoTrash: localized("trash.undo")
        case .openTrash: localized("trash.open")
        case .emptyTrash: localized("trash.emptyMenu")
        case .info: localized("menu.info")
        case .rename: localized("menu.rename")
        case .compress: localized("menu.compress")
        case .duplicate: localized("menu.duplicate")
        case .copy: localized("menu.copy")
        case .copyPath: localized("info.copyPath")
        case .paste: localized("menu.paste")
        case .newFolder: localized("menu.newFolder")
        case .reveal: localized("menu.reveal")
        case .sort: localized("menu.sort")
        case .showHidden: localized("menu.showHidden")
        case .reload: localized("menu.reload")
        case .divider: localized("settings.menuDivider")
        }
    }

    /// 先頭・末尾・連続した区切り線を除く（フォルダ専用の項目などが隠れたときに線だけが残らないようにする）
    static func trimmed(_ commands: [MenuCommand]) -> [MenuCommand] {
        var result: [MenuCommand] = []
        for command in commands where command != .divider || (result.last ?? .divider) != .divider {
            result.append(command)
        }
        if result.last == .divider { result.removeLast() }
        return result
    }
}

/// 右クリックメニューの項目の並び。全ウインドウで共有し、変更は UserDefaults に保存する
@MainActor
@Observable
final class ContextMenuStore {
    static let shared = ContextMenuStore()

    /// 区切り線は複数入るので、項目ごとに識別子を付ける
    struct Entry: Identifiable, Equatable {
        let id = UUID()
        let command: MenuCommand
    }

    private let defaults: UserDefaults
    private var menus: [MenuScope: [Entry]] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for scope in MenuScope.allCases {
            // 新しい版で増えた項目など、知らない名前は読み飛ばす
            let saved = defaults.stringArray(forKey: scope.key)?.compactMap(MenuCommand.init)
                .filter { $0 == .divider || scope.available.contains($0) }
            menus[scope] = (saved ?? scope.defaults).map { Entry(command: $0) }
        }
    }

    func entries(_ scope: MenuScope) -> [Entry] { menus[scope] ?? [] }
    func commands(_ scope: MenuScope) -> [MenuCommand] { entries(scope).map(\.command) }

    /// まだメニューに入っていない項目
    func unused(_ scope: MenuScope) -> [MenuCommand] {
        let used = commands(scope)
        return scope.available.filter { !used.contains($0) }
    }

    /// id の項目の後ろ（nil なら末尾）に足し、足した項目の識別子を返す
    @discardableResult
    func add(_ command: MenuCommand, to scope: MenuScope, after id: Entry.ID? = nil) -> Entry.ID {
        var list = entries(scope)
        let entry = Entry(command: command)
        let index = list.firstIndex { $0.id == id }.map { $0 + 1 } ?? list.count
        list.insert(entry, at: index)
        update(list, scope)
        return entry.id
    }

    func remove(_ id: Entry.ID, from scope: MenuScope) {
        update(entries(scope).filter { $0.id != id }, scope)
    }

    /// destination は移動前の並びでの挿入位置（List の onMove と同じ）
    func move(from source: IndexSet, to destination: Int, in scope: MenuScope) {
        let list = entries(scope)
        let moving = source.map { list[$0] }
        var rest = list.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        rest.insert(contentsOf: moving, at: destination - source.count(in: 0..<destination))
        update(rest, scope)
    }

    func reset(_ scope: MenuScope) {
        menus[scope] = scope.defaults.map { Entry(command: $0) }
        defaults.removeObject(forKey: scope.key)
    }

    private func update(_ list: [Entry], _ scope: MenuScope) {
        menus[scope] = list
        defaults.set(list.map(\.command.rawValue), forKey: scope.key)
    }
}
