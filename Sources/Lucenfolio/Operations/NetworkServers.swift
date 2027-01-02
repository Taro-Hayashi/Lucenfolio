import Foundation
import Network
import Observation
import SystemConfiguration

/// サイドバーの「共有」に並べるサーバ
struct NetworkServer: Identifiable, Equatable {
    let name: String
    /// 接続先（smb://…）
    let address: String
    var id: String { address }

    /// Bonjour で見つけた SMB サーバ。名前の解決は Finder と同じくサービス名のまま OS に任せる
    init?(service: String) {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard let host = service.addingPercentEncoding(withAllowedCharacters: plain) else { return nil }
        self.init(name: service, address: "smb://\(host)._smb._tcp.local")
    }

    /// 「よく使うサーバ」に保存したアドレス
    init?(saved address: String) {
        guard let url = URL(string: address), let host = url.host else { return nil }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.init(name: path.isEmpty ? host : "\(host)/\(path)", address: address)
    }

    private init(name: String, address: String) {
        self.name = name
        self.address = address
    }

    private var url: URL? { URL(string: address) }
    private var path: String { (url?.path ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    /// 同じサーバを指す「NAS._smb._tcp.local」「NAS.local.」「nas」を同じ値にそろえる
    static func hostKey(_ host: String) -> String {
        var key = host.lowercased()
        if key.hasSuffix(".") { key.removeLast() }
        for suffix in ["._smb._tcp.local", ".local"] where key.hasSuffix(suffix) {
            return String(key.dropLast(suffix.count))
        }
        return key
    }

    /// remount（マウント済みボリュームの接続元 URL）がこのサーバの共有か
    func owns(_ remount: URL) -> Bool {
        guard let host = url?.host, let other = remount.host, Self.hostKey(host) == Self.hostKey(other) else { return false }
        return path.isEmpty || path.lowercased() == remount.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }

    /// マウント済みの共有のうち最初のもの
    func mountedVolume() -> URL? {
        let volumes = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeURLForRemountingKey], options: [.skipHiddenVolumes]) ?? []
        return volumes.first { volume in
            (try? volume.resourceValues(forKeys: [.volumeURLForRemountingKey]))?.volumeURLForRemounting.map(owns) ?? false
        }
    }

    /// 見つけたサーバの後ろに、保存したサーバのうち同じサーバを指さないものを続ける
    static func merged(discovered: [NetworkServer], saved: [NetworkServer]) -> [NetworkServer] {
        var result = discovered
        for server in saved where !result.contains(where: { $0.pointsToSamePlace(as: server) }) { result.append(server) }
        return result
    }

    /// 保存した順に並べ、まだ順番のないものは元の並びのまま末尾に置く
    static func sorted(_ servers: [NetworkServer], by order: [String: Int]) -> [NetworkServer] {
        servers.enumerated().sorted { a, b in
            let first = order[a.element.address] ?? Int.max, second = order[b.element.address] ?? Int.max
            return first != second ? first < second : a.offset < b.offset
        }.map(\.element)
    }

    private func pointsToSamePlace(as other: NetworkServer) -> Bool {
        guard let host = url?.host, let otherHost = other.url?.host else { return false }
        return Self.hostKey(host) == Self.hostKey(otherHost) && path.lowercased() == other.path.lowercased()
    }
}

/// 同じネットワークにある SMB サーバを Bonjour で探す
@MainActor
@Observable
final class NetworkServers {
    static let shared = NetworkServers()

    private var discovered: [NetworkServer] = []
    /// サイドバーから外したサーバ（アドレス → 名前）
    private var hidden: [String: String] {
        didSet { UserDefaults.standard.set(hidden, forKey: SettingsKey.hiddenServers) }
    }
    /// アドレス → 並び順。見つかっていないサーバの順番も残す
    private var order: [String: Int] {
        didSet { UserDefaults.standard.set(order, forKey: SettingsKey.serverOrder) }
    }
    @ObservationIgnored private var browser: NWBrowser?

    private init() {
        hidden = UserDefaults.standard.dictionary(forKey: SettingsKey.hiddenServers) as? [String: String] ?? [:]
        order = UserDefaults.standard.dictionary(forKey: SettingsKey.serverOrder) as? [String: Int] ?? [:]
    }

    var servers: [NetworkServer] {
        let all = NetworkServer.merged(discovered: discovered,
                                       saved: ServerConnection.shared.saved.compactMap(NetworkServer.init(saved:)))
        return NetworkServer.sorted(all.filter { hidden[$0.address] == nil }, by: order)
    }

    func move(from: Int, to: Int) {
        for (index, server) in SidebarStore.moved(servers, from: from, to: to).enumerated() { order[server.address] = index }
    }

    var hiddenServers: [(address: String, name: String)] {
        hidden.map { ($0.key, $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func hide(_ server: NetworkServer) { hidden[server.address] = server.name }
    func restore(address: String) { hidden[address] = nil }

    /// 一覧を表示している間だけ探す
    func setBrowsing(_ enabled: Bool) {
        guard enabled else {
            browser?.cancel()
            browser = nil
            discovered = []
            return
        }
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjour(type: "_smb._tcp", domain: nil), using: NWParameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let names = results.compactMap { result -> String? in
                if case .service(let name, _, _, _) = result.endpoint { return name }
                return nil
            }
            MainActor.assumeIsolated { self?.update(names) }
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            guard case .failed = state else { return }
            // ネットワークの切り替えなどで止まったら、少し待って探し直す
            MainActor.assumeIsolated {
                guard let self, let browser, self.browser === browser else { return }
                browser.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    guard let self, self.browser === browser else { return }
                    self.browser = nil
                    self.setBrowsing(true)
                }
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    private func update(_ names: [String]) {
        // ファイル共有がオンの Mac では自分自身も見つかるので除く
        let own = SCDynamicStoreCopyComputerName(nil, nil) as String?
        // 有線と無線の両方で見つかると同じ名前が重なる
        discovered = Set(names).filter { $0 != own }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .compactMap(NetworkServer.init(service:))
    }
}
