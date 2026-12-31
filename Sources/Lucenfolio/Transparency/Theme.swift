import SwiftUI
import Observation

/// テーマ色の調整（色相）。変更は即座に全ビューへ反映され、UserDefaults に保存される。
@Observable
final class ThemeSettings {
    static let shared = ThemeSettings()
    /// 元にしたテーマ本来の色相（background #2d3a56 ≒ 221°）
    static let defaultHue: Double = 221

    /// 色相（0〜360）
    var hue: Double {
        didSet { UserDefaults.standard.set(hue, forKey: SettingsKey.hue) }
    }
    /// 彩度の倍率（0〜2、1 が元の色）
    var saturation: Double {
        didSet { UserDefaults.standard.set(saturation, forKey: SettingsKey.saturation) }
    }

    private init() {
        hue = UserDefaults.standard.object(forKey: SettingsKey.hue) as? Double ?? Self.defaultHue
        saturation = UserDefaults.standard.object(forKey: SettingsKey.saturation) as? Double ?? 1
    }
}

/// 自作の Zed「Translucent」・Ghostty「Dark Translucent」テーマに合わせた色。
/// 文字色は外観にだけ追従し、背景やアイコンなどはテーマの色相と彩度も反映する。
enum Theme {
    static var background: Color { dynamic(dark: 0x2d3a56, light: 0xffffff) }    // background
    static let text = dynamic(dark: 0xdce0e5, light: 0x334155, themed: false)
    static let muted = mutedColor(themed: false)
    static var mutedControl: Color { mutedColor(themed: true) }
    static var accent: Color { dynamic(dark: 0x74ade8, light: 0x2563eb) }        // text.accent
    static var selected: Color { dynamic(dark: 0x4a5f8c, light: 0xa8c4f0, alpha: 0.85) } // element.selected を濃くしたもの
    static var stripe: Color { dynamic(dark: 0x212e4a, light: 0xe8f2ff, alpha: 0.35) }   // element.background を薄くしたもの
    static var hover: Color { dynamic(dark: 0x2a3a58, light: 0xd8eaff, alpha: 0.6) }    // element.hover
    static var dropTarget: Color { dynamic(dark: 0x838994, light: 0x8090b0, alpha: 0.4) } // drop_target.background
    static var border: Color { dynamic(dark: 0x424b5f, light: 0x90a8c0, alpha: 0.3) }     // border
    static var sidebar: Color { dynamic(dark: 0x1a2438, light: 0x8090b0, alpha: 0.14) }   // サイドバーを本体より少し濃くする
    /// ペイン間の区切り帯の背景と両辺の線
    static var paneDivider: Color { dynamic(dark: 0x141d2e, light: 0x8090b0, alpha: 0.48, lightAlpha: 0.24) }
    static var paneDividerBorder: Color { dynamic(dark: 0x7c8aa6, light: 0x64748b, alpha: 0.45, lightAlpha: 0.38) }

    private static func mutedColor(themed: Bool) -> Color {
        dynamic(dark: 0xa9afbc, light: 0x64748b, themed: themed)
    }

    private static func dynamic(dark: UInt32, light: UInt32, alpha: CGFloat = 1,
                                lightAlpha: CGFloat? = nil, themed: Bool = true) -> Color {
        let shift = themed ? (ThemeSettings.shared.hue - ThemeSettings.defaultHue) / 360 : 0
        let saturation = themed ? ThemeSettings.shared.saturation : 1
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let base = NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: isDark ? alpha : (lightAlpha ?? alpha))
            return adjusted(base, hueShift: shift, saturation: saturation)
        })
    }

    private static func adjusted(_ color: NSColor, hueShift: Double, saturation: Double) -> NSColor {
        guard hueShift != 0 || saturation != 1 else { return color }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        h = (h + hueShift).truncatingRemainder(dividingBy: 1)
        if h < 0 { h += 1 }
        s = min(max(s * saturation, 0), 1)
        return NSColor(colorSpace: .sRGB, hue: h, saturation: s, brightness: b, alpha: a)
    }
}
