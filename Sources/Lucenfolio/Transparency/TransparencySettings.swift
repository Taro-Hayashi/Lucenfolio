import AppKit
import SwiftUI

enum TransparencyMode: String, CaseIterable, Identifiable {
    case blur, clear
    var id: String { rawValue }
    var label: String {
        switch self {
        case .blur: localized("settings.blur")
        case .clear: localized("settings.clear")
        }
    }
}

/// 外観（ライト／ダーク）。システムに従うか固定するか
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: localized("settings.system")
        case .light: localized("settings.light")
        case .dark: localized("settings.dark")
        }
    }
    /// システムに従うときはアプリ全体の外観の指定を解除する。
    var appAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// Dock のアプリアイコン
enum AppIcon: String, CaseIterable, Identifiable {
    case dark, light
    var id: String { rawValue }
    var label: String {
        switch self {
        case .dark: localized("settings.darkIcon")
        case .light: localized("settings.lightIcon")
        }
    }
    static let key = "appIcon"

    static var current: AppIcon {
        AppIcon(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .dark
    }

    /// 選んだアイコンを Dock に反映する。Finder 上のアイコンは変わらない
    @MainActor static func apply() {
        switch current {
        case .dark:
            NSApp.applicationIconImage = nil
        case .light:
            NSApp.applicationIconImage = Bundle.main.url(forResource: "LucenfolioLight", withExtension: "icns")
                .flatMap { NSImage(contentsOf: $0) }.map(rounded)
        }
    }

    /// バンドルのアイコンは macOS が角丸にして縁取るが、実行中に差し替えた画像はそのまま出るので、
    /// 同じ形（1024 のうち 824 を角丸半径 185 で切り抜く）に自分で整える
    private static func rounded(_ source: NSImage) -> NSImage {
        let canvas: CGFloat = 1024, inner: CGFloat = 824, radius: CGFloat = 185
        let inset = (canvas - inner) / 2
        let image = NSImage(size: NSSize(width: canvas, height: canvas), flipped: false) { _ in
            let rect = NSRect(x: inset, y: inset, width: inner, height: inner)
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
            source.draw(in: rect)
            return true
        }
        return image
    }
}

enum SettingsKey {
    static let mode = "transparencyMode"
    static let opacity = "backgroundOpacity"
    static let hue = "themeHue"
    static let saturation = "themeSaturation"
    static let appearance = "appearance"
    static let columns = "columnLayout"
    static let favorites = "sidebarFavorites"
    static let volumeOrder = "sidebarVolumeOrder"
    static let hiddenVolumes = "sidebarHiddenVolumes"
    static let paneLayout = "paneLayout"
    static let sidebarWidth = "sidebarWidth"
    static let shareSidebar = "shareSidebar"
    /// 名前順のとき、フォルダを先頭にまとめる（既定はオン）
    static let foldersFirst = "foldersFirstByName"
    /// タブが1枚のペインでもタブバーを表示する。
    static let alwaysShowTabBar = "alwaysShowTabBar"
    static let reverseTabScroll = "reverseTabScroll"
    /// パスバーを表示する（既定はオフ）
    static let showPathBar = "showPathBar"
    static let pathBarPosition = "pathBarPosition"
    /// パスバーが下端にないとき、項目数と空き容量を表示する（既定はオン）
    static let showStatusBar = "showStatusBar"
    /// サイドバーに「共有」を表示する（既定はオン）
    static let showNetwork = "showNetworkServers"
    static let hiddenServers = "sidebarHiddenServers"
    static let serverOrder = "sidebarServerOrder"
    static let sectionOrder = "sidebarSectionOrder"
    static let selectionMenu = "selectionContextMenu"
    static let backgroundMenu = "backgroundContextMenu"
    /// 起動時に前回のタブとフォルダを開く（既定はオン）
    static let restoreSession = "restoreSession"
    static let session = "windowSession"
    static let display = "displayOptions"
    /// 名前変更を始めたとき、拡張子を選択から外す（既定はオン）
    static let renameStemOnly = "renameStemOnly"
    /// 削除した後、次の項目を選択する（既定はオン）
    static let selectNextAfterDelete = "selectNextAfterDelete"
}
