import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.mode) private var mode = TransparencyMode.blur
    @AppStorage(SettingsKey.opacity) private var opacity = 0.4
    @AppStorage(SettingsKey.appearance) private var appearance = Appearance.system
    @AppStorage(AppIcon.key) private var appIcon = AppIcon.dark
    @AppStorage(SettingsKey.foldersFirst) private var foldersFirst = true
    @AppStorage(SettingsKey.reverseTabScroll) private var reverseTabScroll = false

    var body: some View {
        @Bindable var theme = ThemeSettings.shared
        Form {
            Picker("外観", selection: $appearance) {
                ForEach(Appearance.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("透け方", selection: $mode) {
                ForEach(TransparencyMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.radioGroup)
            Slider(value: $opacity, in: 0...1) {
                Text("背景の濃さ")
            } minimumValueLabel: {
                Text("透明")
            } maximumValueLabel: {
                Text("不透明")
            }
            LabeledContent("テーマ色") {
                HStack(alignment: .top, spacing: 16) {
                    HueWheel(hue: $theme.hue)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("色相 \(Int(theme.hue))°").monospacedDigit()
                        Button("元の色に戻す") { theme.hue = ThemeSettings.defaultHue; theme.saturation = 1 }
                            .disabled(theme.hue == ThemeSettings.defaultHue && theme.saturation == 1)
                    }
                    .padding(.top, 4)
                }
                .padding(.top, 4)
            }
            Slider(value: $theme.saturation, in: 0...2) {
                Text("彩度")
            } minimumValueLabel: {
                Text("淡い")
            } maximumValueLabel: {
                Text("鮮やか")
            }
            Picker("アプリアイコン", selection: $appIcon) {
                ForEach(AppIcon.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: appIcon) { _, _ in AppIcon.apply() }
            Toggle("名前順でフォルダを常に先頭に表示", isOn: $foldersFirst)
            Toggle("タブバーのホイール方向を反転", isOn: $reverseTabScroll)
                .help("タブが収まらないとき、縦・横のホイールでタブ一覧を動かす方向を反転します。")
        }
        .padding(20)
        .frame(width: 460)
    }
}
