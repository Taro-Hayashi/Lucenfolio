import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label(localized("settings.general"), systemImage: "gearshape") }
            ContextMenuSettings().tabItem { Label(localized("settings.menu"), systemImage: "contextualmenu.and.cursorarrow") }
        }
    }
}

private struct GeneralSettings: View {
    @AppStorage(SettingsKey.mode) private var mode = TransparencyMode.blur
    @AppStorage(SettingsKey.opacity) private var opacity = 0.4
    @AppStorage(SettingsKey.appearance) private var appearance = Appearance.system
    @AppStorage(AppIcon.key) private var appIcon = AppIcon.dark
    @AppStorage(SettingsKey.foldersFirst) private var foldersFirst = true
    @AppStorage(SettingsKey.reverseTabScroll) private var reverseTabScroll = false
    @AppStorage(SettingsKey.restoreSession) private var restoreSession = true
    @AppStorage(SettingsKey.renameStemOnly) private var renameStemOnly = true
    @AppStorage(SettingsKey.selectNextAfterDelete) private var selectNextAfterDelete = true

    var body: some View {
        @Bindable var theme = ThemeSettings.shared
        Form {
            Picker(localized("settings.appearance"), selection: $appearance) {
                ForEach(Appearance.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker(localized("settings.background"), selection: $mode) {
                ForEach(TransparencyMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.radioGroup)
            Slider(value: $opacity, in: 0...1) {
                Text(localized("settings.opacity"))
            } minimumValueLabel: {
                Text(localized("settings.transparent"))
            } maximumValueLabel: {
                Text(localized("settings.opaque"))
            }
            LabeledContent(localized("settings.theme")) {
                HStack(alignment: .top, spacing: 16) {
                    HueWheel(hue: $theme.hue)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(localized("settings.hue", Int(theme.hue))).monospacedDigit()
                        Button(localized("settings.reset")) { theme.hue = ThemeSettings.defaultHue; theme.saturation = 1 }
                            .disabled(theme.hue == ThemeSettings.defaultHue && theme.saturation == 1)
                    }
                    .padding(.top, 4)
                }
                .padding(.top, 4)
            }
            Slider(value: $theme.saturation, in: 0...2) {
                Text(localized("settings.saturation"))
            } minimumValueLabel: {
                Text(localized("settings.muted"))
            } maximumValueLabel: {
                Text(localized("settings.vivid"))
            }
            Picker(localized("settings.icon"), selection: $appIcon) {
                ForEach(AppIcon.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: appIcon) { _, _ in AppIcon.apply() }
            Toggle(localized("settings.foldersFirst"), isOn: $foldersFirst)
            Toggle(localized("settings.restoreSession"), isOn: $restoreSession)
            Toggle(localized("settings.renameStemOnly"), isOn: $renameStemOnly)
            Toggle(localized("settings.selectNextAfterDelete"), isOn: $selectNextAfterDelete)
            Toggle(localized("settings.reverseScroll"), isOn: $reverseTabScroll)
                .help(localized("settings.reverseScrollHelp"))
        }
        .padding(20)
        .frame(width: 460)
    }
}
