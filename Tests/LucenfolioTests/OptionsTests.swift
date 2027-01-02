import AppKit
import XCTest
@testable import Lucenfolio

final class OptionsTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let suite = UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private var child: URL { root.appendingPathComponent("child", isDirectory: true) }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        for name in ["a.txt", "b.tar.gz", "c", ".hidden"] {
            try Data("x".utf8).write(to: root.appendingPathComponent(name))
        }
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: root)
    }

    private func names(_ urls: [URL]) -> [String] { urls.map(\.lastPathComponent) }

    // MARK: 名前変更

    func testRenameSelectsNameWithoutExtension() throws {
        let folder = root.appendingPathComponent("folder.v2", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func stem(_ url: URL) -> String {
            (url.lastPathComponent as NSString).substring(with: FileItem(url: url).stemRange)
        }
        XCTAssertEqual(stem(root.appendingPathComponent("a.txt")), "a")
        XCTAssertEqual(stem(root.appendingPathComponent("b.tar.gz")), "b.tar")
        XCTAssertEqual(stem(root.appendingPathComponent("c")), "c")
        XCTAssertEqual(stem(root.appendingPathComponent(".hidden")), ".hidden")
        XCTAssertEqual(stem(folder), "folder.v2")
        XCTAssertEqual(stem(root.appendingPathComponent("写真👍.png")), "写真👍")
    }

}
