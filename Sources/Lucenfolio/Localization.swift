import Foundation

enum AppLanguage: String {
    case english = "en"
    case japanese = "ja"

    static let current = AppLanguage(preferredLanguages: Locale.preferredLanguages)

    // 日本語が第2候補以降にあっても、優先言語が日本語以外なら英語にする。
    init(preferredLanguages: [String]) {
        let first = preferredLanguages.first ?? "en"
        self = Locale.Language(identifier: first).languageCode == .japanese ? .japanese : .english
    }

    var locale: Locale {
        self == .japanese ? Locale(identifier: "ja_JP") : Locale(identifier: "en_US")
    }

    // アプリでは Contents/Resources、swift run とテストでは SwiftPM のリソースを使う。
    var bundle: Bundle {
        let resources: Bundle = Bundle.main.bundleURL.pathExtension == "app" ? .main : .module
        guard let url = resources.url(forResource: rawValue, withExtension: "lproj"),
              let bundle = Bundle(url: url) else { return resources }
        return bundle
    }
}

private let languageBundle = AppLanguage.current.bundle

func localized(_ key: String, _ arguments: CVarArg...) -> String {
    let format = languageBundle.localizedString(forKey: key, value: nil, table: nil)
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}

func localizedByteCount(_ bytes: Int64) -> String {
    bytes.formatted(.byteCount(style: .file).locale(AppLanguage.current.locale))
}
