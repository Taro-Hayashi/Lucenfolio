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
    @FocusedValue(\.browser) private var model

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(localized("menu.settings")) { openSettings() }
                .keyboardShortcut(",")
        }
        CommandGroup(after: .appSettings) {
            Divider()
            Button(localized("trash.open")) { model?.openTrash() }.disabled(model == nil)
            Button(localized("trash.emptyMenu")) { Trash.empty() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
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
    @AppStorage(SettingsKey.pathBarPosition) private var pathBarPosition = PathBarPosition.bottom
    @AppStorage(SettingsKey.showStatusBar) private var showStatusBar = true
    @AppStorage(SettingsKey.shareSidebar) private var shareSidebar = false
    @AppStorage(SettingsKey.showNetwork) private var showNetwork = true

    private var undoesTrash: Bool { model?.renaming == nil && model != nil && TrashHistory.shared.canUndo }

    /// 名前変更などでテキスト欄を編集中なら、その欄に標準の編集操作を送って true を返す
    @discardableResult
    private func editingText(_ action: Selector) -> Bool {
        guard NSApp.keyWindow?.firstResponder is NSText else { return false }
        return NSApp.sendAction(action, to: nil, from: nil)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(localized("menu.newWindow")) { openWindow(id: "main") }.keyboardShortcut("n")
            Button(localized("menu.newTab")) { window?.activePane.newTab() }.keyboardShortcut("t")
                .disabled(window == nil)
            Button(localized("menu.newFolder")) { model?.makeNewFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button(localized("menu.info")) {
                if !(NSApp.keyWindow?.firstResponder is NSText) { model?.showInfo() }
            }
            .keyboardShortcut("i")
            Button(localized("menu.duplicate")) {
                if !(NSApp.keyWindow?.firstResponder is NSText) { model?.duplicateSelection() }
            }
            .keyboardShortcut("d")
            Button(localized("menu.compress")) { model?.compressSelection() }
        }
        CommandGroup(replacing: .saveItem) {
            Button(localized("menu.closeTab")) { window?.closeTabInActivePane() }.keyboardShortcut("w")
            Button(localized("menu.closeWindow")) { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .undoRedo) {
            // Finder と同じく ⌘Z でゴミ箱から戻す。文字の編集中は、その欄の入力を取り消す
            Button(localized(undoesTrash ? "trash.undoMenu" : "menu.undo")) {
                if !editingText(Selector(("undo:"))) { model?.undoTrash() }
            }
            .keyboardShortcut("z")
            Button(localized("menu.redo")) { editingText(Selector(("redo:"))) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            // 名前変更中はテキスト欄の文字に対する操作にする
            Button(localized("menu.cut")) { editingText(#selector(NSText.cut(_:))) }.keyboardShortcut("x")
            Button(localized("menu.copy")) { if !editingText(#selector(NSText.copy(_:))) { model?.copySelection() } }.keyboardShortcut("c")
            Button(localized("menu.paste")) { if !editingText(#selector(NSText.paste(_:))) { model?.paste(move: false) } }.keyboardShortcut("v")
            Button(localized("menu.moveHere")) { model?.paste(move: true) }.keyboardShortcut("v", modifiers: [.command, .option])
            Divider()
            Button(localized("menu.trash")) {
                if !editingText(#selector(NSResponder.deleteToBeginningOfLine(_:))) { model?.trashSelection() }
            }
            .keyboardShortcut(.delete)
            Button(localized("menu.selectAll")) {
                if !editingText(#selector(NSText.selectAll(_:))) { model.map { $0.selection = Set($0.items.map(\.id)) } }
            }
            .keyboardShortcut("a")
        }
        CommandMenu(localized("menu.go")) {
            Button(localized("menu.back")) { model?.goBack() }.keyboardShortcut("[")
            Button(localized("menu.forward")) { model?.goForward() }.keyboardShortcut("]")
            Button(localized("menu.up")) { model?.goUp() }.keyboardShortcut(.upArrow)
            Button(localized("menu.open")) { model?.openSelection() }.keyboardShortcut(.downArrow)
            Divider()
            Button("iCloud Drive") { model?.go(to: ICloudDrive.root) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(!ICloudDrive.isAvailable)
            Button(localized("menu.goToFolder")) { window?.showingGoToFolder = true }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Button(localized("menu.connect")) { window?.showingConnectServer = true }.keyboardShortcut("k")
            Divider()
            Button(localized("menu.nextTab")) { window?.activePane.selectNext() }.keyboardShortcut("]", modifiers: [.command, .shift])
            Button(localized("menu.previousTab")) { window?.activePane.selectPrevious() }.keyboardShortcut("[", modifiers: [.command, .shift])
            Button(localized("menu.nextPane")) { window?.activateOtherPane() }.keyboardShortcut("p", modifiers: [.command, .option])
        }
        CommandGroup(before: .toolbar) {
            Button(localized("menu.list")) { model?.viewStyle = .list }.keyboardShortcut("1")
            Button(localized("menu.icons")) { model?.viewStyle = .icons }.keyboardShortcut("2")
            Button(model?.showHidden == true ? localized("menu.hideHidden") : localized("menu.showHidden")) {
                model?.toggleHidden()
            }
            .keyboardShortcut(".", modifiers: [.command, .shift])
            Button(localized("menu.reload")) { model?.reload() }.keyboardShortcut("r")
            Divider()
            Toggle(localized("menu.tabBar"), isOn: $alwaysShowTabBar)
            Button(showPathBar ? localized("menu.hidePath") : localized("menu.showPath")) { showPathBar.toggle() }
            Picker(localized("menu.pathPosition"), selection: $pathBarPosition) {
                ForEach(PathBarPosition.allCases) { Text($0.label).tag($0) }
            }
            .disabled(!showPathBar)
            Toggle(localized("menu.statusBar"), isOn: $showStatusBar)
                .disabled(showPathBar && pathBarPosition == .bottom)
            Toggle(localized("menu.shareSidebar"), isOn: $shareSidebar)
            Toggle(localized("menu.showNetwork"), isOn: $showNetwork)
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
