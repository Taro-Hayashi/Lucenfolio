import SwiftUI
import XCTest
@testable import Lucenfolio

final class ThemeTests: XCTestCase {
    @MainActor func testTextColorsFollowOnlyAppearance() {
        let settings = ThemeSettings.shared
        let original = (settings.hue, settings.saturation)
        defer { (settings.hue, settings.saturation) = original }

        func colors(_ color: Color) -> [Color.Resolved] {
            [ColorScheme.light, .dark].map { scheme in
                var environment = EnvironmentValues()
                environment.colorScheme = scheme
                return color.resolve(in: environment)
            }
        }

        settings.hue = ThemeSettings.defaultHue
        settings.saturation = 1
        let text = colors(Theme.text)
        let muted = colors(Theme.muted)
        let selected = colors(Theme.selected)
        XCTAssertNotEqual(text[0], text[1])
        XCTAssertNotEqual(muted[0], muted[1])
        XCTAssertEqual(colors(Theme.mutedControl), muted)

        for (hue, saturation) in [(30.0, 1.0), (ThemeSettings.defaultHue, 0.0), (120.0, 2.0)] {
            settings.hue = hue
            settings.saturation = saturation
            XCTAssertEqual(colors(Theme.text), text)
            XCTAssertEqual(colors(Theme.muted), muted)
            XCTAssertNotEqual(colors(Theme.mutedControl), muted)
            XCTAssertNotEqual(colors(Theme.selected), selected)
        }
    }
}
