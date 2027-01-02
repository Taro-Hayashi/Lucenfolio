import Foundation

/// 次に起動したときに戻すウインドウの状態（UserDefaults に保存）
struct WindowSession: Codable, Equatable {
    struct Tab: Codable, Equatable {
        var url: URL
        var display: DisplayOptions

        /// 削除されたフォルダや、接続していないドライブは戻せない
        var isAvailable: Bool {
            if ICloudDrive.isRoot(url) { return ICloudDrive.isAvailable }
            var isDirectory: ObjCBool = false
            return url.isFileURL && FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }
    }

    struct Pane: Codable, Equatable {
        var tabs: [Tab]
        var selected: Int
    }

    var layout: PaneLayout
    var panes: [Pane]
    var active: Int
    var split: Double

    static func load(from defaults: UserDefaults) -> WindowSession? {
        guard defaults.object(forKey: SettingsKey.restoreSession) as? Bool ?? true,
              let data = defaults.data(forKey: SettingsKey.session),
              let session = try? JSONDecoder().decode(WindowSession.self, from: data),
              session.panes.count == (session.layout == .single ? 1 : 2),
              session.panes.allSatisfy({ !$0.tabs.isEmpty }) else { return nil }
        return session
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: SettingsKey.session)
    }
}

/// タブごとの表示方法。最後に選んだものを、次に開くタブの初期値として保存する
struct DisplayOptions: Codable, Equatable {
    var viewStyle = ViewStyle.list
    var sortKey = SortKey.name
    var ascending = true
    var showHidden = false

    static func load(from defaults: UserDefaults) -> DisplayOptions {
        defaults.data(forKey: SettingsKey.display)
            .flatMap { try? JSONDecoder().decode(DisplayOptions.self, from: $0) } ?? DisplayOptions()
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: SettingsKey.display)
    }
}
