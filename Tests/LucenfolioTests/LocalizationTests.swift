import XCTest
@testable import Lucenfolio

final class LocalizationTests: XCTestCase {
    func testOnlyTheFirstLanguageSelectsJapanese() {
        for tag in ["ja", "ja-JP", "ja_US"] {
            XCTAssertEqual(AppLanguage(preferredLanguages: [tag, "en"]), .japanese)
        }
        for tag in ["en-US", "zh-Hant", "fr-JP", "ko", "de-DE"] {
            XCTAssertEqual(AppLanguage(preferredLanguages: [tag, "ja"]), .english)
        }
        XCTAssertEqual(AppLanguage(preferredLanguages: []), .english)
    }

    func testMatchingLocalizations() throws {
        func strings(_ language: AppLanguage) throws -> [String: String] {
            let url = try XCTUnwrap(language.bundle.url(forResource: "Localizable", withExtension: "strings"))
            let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            return try XCTUnwrap(plist as? [String: String])
        }
        let en = try strings(.english)
        let ja = try strings(.japanese)
        XCTAssertEqual(en["menu.settings"], "Settings…")
        XCTAssertEqual(ja["menu.settings"], "設定…")
        XCTAssertEqual(Set(en.keys), Set(ja.keys))
        for (key, value) in en {
            let translation = try XCTUnwrap(ja[key])
            XCTAssertFalse(value.isEmpty || translation.isEmpty, key)
            let pattern = #/%(@|ld)/#
            XCTAssertEqual(value.matches(of: pattern).map { $0.output.0 },
                           translation.matches(of: pattern).map { $0.output.0 }, key)
        }
    }

    @MainActor func testLabelsAndTransferFormatting() async {
        let japanese = AppLanguage.current == .japanese
        XCTAssertEqual(Column.name.title, japanese ? "名前" : "Name")
        XCTAssertEqual(TransparencyMode.blur.label, japanese ? "磨りガラス" : "Frosted Glass")
        XCTAssertEqual(PaneLayout.vertical.label, japanese ? "左右に分割" : "Split Left and Right")
        XCTAssertEqual(FileTransferManager.title(for: .copy, names: ["100%完了.txt"]),
                       japanese ? "「100%完了.txt」をコピー中…" : "Copying “100%完了.txt”…")
        XCTAssertEqual(FileTransferManager.title(for: .move, names: ["a", "b"]),
                       japanese ? "2項目を移動中…" : "Moving 2 items…")
        XCTAssertEqual(TransferJob.formatRemaining(95),
                       japanese ? "残り約 1 分 35 秒" : "About 1 min 35 sec left")
    }
}
