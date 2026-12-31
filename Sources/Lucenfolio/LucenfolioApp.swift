import SwiftUI

@main
struct LucenfolioApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @AppStorage(SettingsKey.appearance) private var appearance = Appearance.system

    init() {
        // 画面全体を切り替える標準タブとペイン内タブを併用しない。
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            WindowView()
                .frame(minWidth: 640, minHeight: 400)
        }
        .windowToolbarStyle(.unified)
        .commands { BrowserCommands() }
        .onChange(of: appearance, initial: true) { _, value in
            NSApp.appearance = value.appAppearance
        }

        Settings { SettingsView() }
            .commands { SettingsCommands() }
    }
}

private struct SettingsCommands: Commands {
    @Environment(\.openSettings) private var openSettings

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("設定…") { openSettings() }
                .keyboardShortcut(",")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 新しいウィンドウを開く手段（WindowView が openWindow を渡す）
    @MainActor static var openNewWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // swift run でもDockに出て前面に来るようにする
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        MainActor.assumeIsolated {
            _ = ServerConnection.shared
            AppIcon.apply()
        }
    }

    /// ウィンドウを全部閉じたあと Dock をクリックしたら新しいウィンドウを出す
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { MainActor.assumeIsolated { Self.openNewWindow?() } }
        return hasVisibleWindows
    }
}

struct BrowserCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.browser) private var model
    @FocusedValue(\.windowState) private var window
    @AppStorage(SettingsKey.alwaysShowTabBar) private var alwaysShowTabBar = false
    @AppStorage(SettingsKey.showPathBar) private var showPathBar = false

    /// 名前変更などでテキスト欄を編集中なら、その欄に標準の編集操作を送って true を返す
    @discardableResult
    private func editingText(_ action: Selector) -> Bool {
        guard NSApp.keyWindow?.firstResponder is NSText else { return false }
        return NSApp.sendAction(action, to: nil, from: nil)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新規ウインドウ") { openWindow(id: "main") }.keyboardShortcut("n")
            Button("新規タブ") { window?.activePane.newTab() }.keyboardShortcut("t")
                .disabled(window == nil)
            Button("新規フォルダ") { model?.makeNewFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button("情報を見る") {
                if !(NSApp.keyWindow?.firstResponder is NSText) { model?.showInfo() }
            }
            .keyboardShortcut("i")
            Button("複製") {
                if !(NSApp.keyWindow?.firstResponder is NSText) { model?.duplicateSelection() }
            }
            .keyboardShortcut("d")
            Button("圧縮") { model?.compressSelection() }
        }
        CommandGroup(replacing: .saveItem) {
            Button("タブを閉じる") { window?.closeTabInActivePane() }.keyboardShortcut("w")
            Button("ウインドウを閉じる") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            // 名前変更中はテキスト欄の文字に対する操作にする
            Button("カット") { editingText(#selector(NSText.cut(_:))) }.keyboardShortcut("x")
            Button("コピー") { if !editingText(#selector(NSText.copy(_:))) { model?.copySelection() } }.keyboardShortcut("c")
            Button("ペースト") { if !editingText(#selector(NSText.paste(_:))) { model?.paste(move: false) } }.keyboardShortcut("v")
            Button("ここに移動") { model?.paste(move: true) }.keyboardShortcut("v", modifiers: [.command, .option])
            Divider()
            Button("ゴミ箱に入れる") { model?.trashSelection() }.keyboardShortcut(.delete)
            Button("すべてを選択") {
                if !editingText(#selector(NSText.selectAll(_:))) { model.map { $0.selection = Set($0.items.map(\.id)) } }
            }
            .keyboardShortcut("a")
        }
        CommandMenu("移動") {
            Button("戻る") { model?.goBack() }.keyboardShortcut("[")
            Button("進む") { model?.goForward() }.keyboardShortcut("]")
            Button("上の階層") { model?.goUp() }.keyboardShortcut(.upArrow)
            Button("開く") { model?.openSelection() }.keyboardShortcut(.downArrow)
            Divider()
            Button("iCloud Drive") { model?.go(to: ICloudDrive.root) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(!ICloudDrive.isAvailable)
            Button("フォルダへ移動…") { window?.showingGoToFolder = true }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Button("サーバへ接続…") { window?.showingConnectServer = true }.keyboardShortcut("k")
            Divider()
            Button("次のタブ") { window?.activePane.selectNext() }.keyboardShortcut("]", modifiers: [.command, .shift])
            Button("前のタブ") { window?.activePane.selectPrevious() }.keyboardShortcut("[", modifiers: [.command, .shift])
            Button("隣のペインへ") { window?.activateOtherPane() }.keyboardShortcut("p", modifiers: [.command, .option])
        }
        CommandGroup(before: .toolbar) {
            Button("リスト表示") { model?.viewStyle = .list }.keyboardShortcut("1")
            Button("アイコン表示") { model?.viewStyle = .icons }.keyboardShortcut("2")
            Button(model?.showHidden == true ? "隠しファイルを隠す" : "隠しファイルを表示") {
                model.map { $0.showHidden.toggle(); $0.reload() }
            }
            .keyboardShortcut(".", modifiers: [.command, .shift])
            Button("再読み込み") { model?.reload() }.keyboardShortcut("r")
            Divider()
            Toggle("タブバーを表示", isOn: $alwaysShowTabBar)
            Button(showPathBar ? "パスバーを隠す" : "パスバーを表示") { showPathBar.toggle() }
            Divider()
            if let model { SortMenu(model: model) }
            Divider()
            ForEach(Array(PaneLayout.allCases.enumerated()), id: \.element) { index, layout in
                Button(layout.label) { window?.setLayout(layout) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
            }
            Divider()
        }
    }
}
