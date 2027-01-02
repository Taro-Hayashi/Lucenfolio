import AppKit
import DiskArbitration
import Observation

/// サイドバー「よく使う項目」の1件
struct FavoriteEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var url: URL
}

/// サイドバーの見出しごとのまとまり。rawValue を保存するので変えない
enum SidebarSection: String, CaseIterable {
    case favorites, volumes, network

    /// 保存した並び。知らない名前と重複は除き、新しく増えたものは末尾に足す
    static func ordered(_ saved: [String]) -> [SidebarSection] {
        var result: [SidebarSection] = []
        for section in saved.compactMap(SidebarSection.init) + allCases where !result.contains(section) {
            result.append(section)
        }
        return result
    }

    /// 上下に offset だけ動かしたときの移動先。隣のまとまりの半分を越えたら入れ替わる
    static func destination(from index: Int, offset: CGFloat, heights: [CGFloat]) -> Int {
        var target = index
        var passed: CGFloat = 0
        let step = offset < 0 ? -1 : 1
        while heights.indices.contains(target + step) {
            let height = heights[target + step]
            guard abs(offset) > passed + height / 2 else { break }
            passed += height
            target += step
        }
        return target
    }
}

/// サイドバーの内容。全ウィンドウ・ペインで共有し、変更は UserDefaults に保存する。
/// 表示名はフォルダ名・ボリューム名のまま（Finder と同じ）で、並び順と表示・非表示だけを持つ
@MainActor
@Observable
final class SidebarStore {
    static let shared = SidebarStore()

    var favorites: [FavoriteEntry] {
        didSet { if favorites != oldValue { save(favorites, key: SettingsKey.favorites) } }
    }
    /// ボリュームの識別子 → 並び順
    private var volumeOrder: [String: Int] {
        didSet { if volumeOrder != oldValue { save(volumeOrder, key: SettingsKey.volumeOrder) } }
    }
    /// サイドバーから外したボリューム（識別子 → 外したときの名前。再追加のメニューに使う）
    private var hidden: [String: String] {
        didSet { if hidden != oldValue { save(hidden, key: SettingsKey.hiddenVolumes) } }
    }
    private var mounted: [URL] = []
    /// まとまりの並び順
    private(set) var sections: [SidebarSection] {
        didSet { UserDefaults.standard.set(sections.map(\.rawValue), forKey: SettingsKey.sectionOrder) }
    }

    /// 表示するボリューム（保存した並び順、未登録のものは末尾）
    var volumes: [URL] { mounted.filter { hidden[Self.key(for: $0)] == nil } }
    /// 外したボリューム（識別子と名前）
    var hiddenVolumes: [(key: String, name: String)] {
        hidden.map { ($0.key, $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private init() {
        favorites = Self.load([FavoriteEntry].self, key: SettingsKey.favorites) ?? Self.defaultFavorites
        volumeOrder = Self.load([String: Int].self, key: SettingsKey.volumeOrder) ?? [:]
        hidden = Self.load([String: String].self, key: SettingsKey.hiddenVolumes) ?? [:]
        sections = SidebarSection.ordered(UserDefaults.standard.stringArray(forKey: SettingsKey.sectionOrder) ?? [])
        reloadVolumes()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.volumesChanged() }
            }
        }
        // 取り出さずに抜かれたディスク（書き込み後に再起動するキーボードなど）は NSWorkspace の通知が来ないことがあるので、
        // DiskArbitration でディスクの消失も見張る
        if let session = DASessionCreate(kCFAllocatorDefault) {
            daSession = session
            DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            let context = Unmanaged.passUnretained(self).toOpaque()
            DARegisterDiskDisappearedCallback(session, nil, { _, context in
                guard let context else { return }
                let store = Unmanaged<SidebarStore>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { store.volumesChanged() }
            }, context)
        }
    }

    private var daSession: DASession?

    /// マウント状況が変わった。通知の時点ではマウント一覧がまだ更新されていないことがあるので、少し後にもう一度読み直す
    private func volumesChanged() {
        reloadVolumes()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.reloadVolumes() }
    }


    private static var defaultFavorites: [FavoriteEntry] {
        let fm = FileManager.default
        let dirs: [FileManager.SearchPathDirectory] = [.desktopDirectory, .documentDirectory, .downloadsDirectory]
        let urls = [fm.homeDirectoryForCurrentUser] + dirs.compactMap { fm.urls(for: $0, in: .userDomainMask).first }
            + [URL(fileURLWithPath: "/Applications")]
        return urls.map { FavoriteEntry(url: $0) }
    }

    /// visible は表示中のまとまり。隠しているものは末尾に回す
    func moveSection(from: Int, to: Int, visible: [SidebarSection]) {
        guard from != to else { return }
        sections = Self.moved(visible, from: from, to: to) + sections.filter { !visible.contains($0) }
    }

    // MARK: よく使う項目

    /// フォルダだけを追加する。すでにあるものは無視し、追加できたかを返す
    @discardableResult
    func addFavorite(_ url: URL) -> Bool {
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return false }
        let target = url.standardizedFileURL
        guard !favorites.contains(where: { $0.url.standardizedFileURL == target }) else { return false }
        favorites.append(FavoriteEntry(url: target))
        return true
    }

    func removeFavorite(id: FavoriteEntry.ID) {
        favorites.removeAll { $0.id == id }
    }

    func moveFavorite(from: Int, to: Int) {
        favorites = Self.moved(favorites, from: from, to: to)
    }

    // MARK: 場所

    func removeVolume(_ url: URL) {
        hidden[Self.key(for: url)] = FileManager.default.displayName(atPath: url.path)
    }

    func restoreVolume(key: String) {
        hidden[key] = nil
    }

    /// 取り出せるボリュームか（外部ディスク、ネットワーク、ディスクイメージなど。起動ディスクは除く）
    nonisolated static func isEjectable(_ url: URL) -> Bool {
        guard url.path != "/" else { return false }
        let keys: Set<URLResourceKey> = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey,
                                         .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        guard let v = try? url.resourceValues(forKeys: keys), v.volumeIsRootFileSystem != true else { return false }
        return v.volumeIsEjectable == true || v.volumeIsRemovable == true
            || v.volumeIsLocal == false || v.volumeIsInternal == false
    }

    /// ボリュームをアンマウントして取り出す。失敗したら理由をアラートで表示する
    func eject(_ url: URL) {
        let name = FileManager.default.displayName(atPath: url.path)
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
        } catch {
            let alert = NSAlert()
            alert.messageText = localized("sidebar.ejectFailed", name)
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    func moveVolume(from: Int, to: Int) {
        let shown = Self.moved(volumes, from: from, to: to)
        // 表示中のボリュームの並び順を保存し直す
        for (index, url) in shown.enumerated() { volumeOrder[Self.key(for: url)] = index }
        reloadVolumes()
    }

    private func reloadVolumes() {
        // 抜かれた直後でまだ一覧に残っているボリュームは除く
        let urls = (FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeUUIDStringKey], options: [.skipHiddenVolumes]) ?? [])
            .filter { (try? $0.checkResourceIsReachable()) == true }
        let sorted = urls.enumerated().sorted { a, b in
            let oa = volumeOrder[Self.key(for: a.element)] ?? Int.max
            let ob = volumeOrder[Self.key(for: b.element)] ?? Int.max
            return oa != ob ? oa < ob : a.offset < b.offset
        }.map(\.element)
        if sorted != mounted { mounted = sorted }
    }

    /// ボリュームの識別子。UUID が取れないものはパスで代用する
    private static func key(for url: URL) -> String {
        return (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString ?? url.path
    }

    // MARK: 共通

    nonisolated static func moved<T>(_ list: [T], from: Int, to: Int) -> [T] {
        guard list.indices.contains(from), list.indices.contains(to), from != to else { return list }
        var result = list
        let item = result.remove(at: from)
        result.insert(item, at: to)
        return result
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
