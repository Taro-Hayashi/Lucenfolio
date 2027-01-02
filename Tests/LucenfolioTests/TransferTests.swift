import XCTest
@testable import Lucenfolio

final class TransferTests: XCTestCase {
    private typealias Ops = FileOperations
    private var japanese: Bool { AppLanguage.current == .japanese }
    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private let replace = Ops.ConflictPolicy(applying: .replace)

    override func setUpWithError() throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: root) }

    private func dir(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult private func file(_ name: String, _ text: String = "new") throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
        return url
    }

    private func read(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }

    func testMovingSelectionRevealsSelectedItem() async throws {
        for name in ["a", "b", "c"] { try file(name) }
        await MainActor.run {
            let model = BrowserModel(start: root)
            XCTAssertNil(model.revealed)
            for (offset, name) in [(1, "a"), (1, "b"), (1, "c"), (1, "c"), (-1, "b")] {
                model.moveSelection(by: offset)
                XCTAssertEqual(model.revealed?.lastPathComponent, name)
                XCTAssertEqual(model.selection, model.revealed.map { [$0] })
            }
        }
    }

    func testScrollAnchorStaysWithinShortenedList() async throws {
        let folder = try dir("folder")
        for name in ["folder/a", "folder/b", "folder/c", "x"] { try file(name) }
        try await MainActor.run {
            let model = BrowserModel(start: root)
            let id = { (name: String) in try XCTUnwrap(model.items.first { $0.url.lastPathComponent == name }).id }
            let toggle = { model.toggleExpand(try XCTUnwrap(model.items.first)) }
            // 元の位置が一覧の末尾を越えるときは、残った項目のうち最も近いものに合わせ直す
            try toggle()
            model.scrollAnchor = try id("c")
            try toggle()
            XCTAssertEqual(model.scrollAnchor, try id("folder"))
            XCTAssertEqual(model.listGeneration, 1)
            // 先頭の項目が残るなら、その項目を保つ
            try toggle()
            model.scrollAnchor = try id("x")
            try toggle()
            XCTAssertEqual(model.scrollAnchor, try id("x"))
            XCTAssertEqual(model.listGeneration, 2)
            // 位置が一覧に収まるなら作り直さない
            try toggle()
            model.scrollAnchor = try id("a")
            try toggle()
            XCTAssertEqual(model.listGeneration, 2)
            // 別のフォルダへ移ったときは、前の位置を引き継がない
            model.scrollAnchor = try id("x")
            model.go(to: folder)
            XCTAssertNil(model.scrollAnchor)
            XCTAssertEqual(model.listGeneration, 2)
        }
    }

    func testTrashCancellationInvalidatesOnlyThatRequest() async throws {
        let item = try file("a")
        let other = try file("b")
        try await MainActor.run {
            let model = BrowserModel(start: root)
            let first = try XCTUnwrap(Ops.trash([item]) { _ in throw CocoaError(.featureUnsupported) })
            model.pendingDeletion = first
            model.pendingDeletion = nil
            model.confirmDeletion(first)
            XCTAssertEqual(try read("a"), "new")

            let second = try XCTUnwrap(Ops.trash([other]) { _ in throw CocoaError(.featureUnsupported) })
            model.pendingDeletion = second
            model.confirmDeletion(first)
            XCTAssertEqual(model.pendingDeletion?.id, second.id)
            model.selection = [item]
            model.confirmDeletion(second)
            XCTAssertNil(model.pendingDeletion)
            XCTAssertEqual(try read("a"), "new")
            XCTAssertFalse(fm.fileExists(atPath: other.path))
        }
    }

    func testDeletionConfirmationNamesSingleItem() throws {
        let folder = try dir("2026-12-29-Lucenfolio-review")
        let request = try XCTUnwrap(Ops.trash([folder]) { _ in throw CocoaError(.featureUnsupported) })
        XCTAssertEqual(request.confirmationTitle, japanese
            ? "“2026-12-29-Lucenfolio-review” を削除してもよろしいですか?"
            : "Are you sure you want to delete “2026-12-29-Lucenfolio-review”?")
        XCTAssertEqual(request.confirmationMessage, japanese
            ? "この項目はすぐに削除されます。この操作は取り消せません。"
            : "This item will be deleted immediately. You can’t undo this action.")
    }

    func testTrashSuccessNeedsNoConfirmation() throws {
        let item = try file("a")
        let trash = root.appendingPathComponent("trashed")
        XCTAssertNil(try Ops.trash([item]) { try fm.moveItem(at: $0, to: trash) })
        XCTAssertEqual(try read("trashed"), "new")
    }

    func testTrashConfirmsOnlyUnsupportedTopLevelItems() throws {
        let local = try file("local")
        let remote = try file("remote")
        let folder = try dir("folder")
        let child = try file("folder/child")
        let trash = root.appendingPathComponent("trashed")
        let request = try XCTUnwrap(Ops.trash([local, remote, child, folder]) { url in
            XCTAssertNotEqual(url, child)
            guard url == local else { throw CocoaError(.featureUnsupported) }
            try fm.moveItem(at: url, to: trash)
        })
        XCTAssertTrue(fm.fileExists(atPath: child.path))
        XCTAssertTrue(fm.fileExists(atPath: remote.path))
        XCTAssertEqual(request.confirmationTitle, japanese
            ? "2項目を削除してもよろしいですか?"
            : "Are you sure you want to delete 2 items?")
        XCTAssertEqual(request.confirmationMessage, japanese
            ? "これらの項目はすぐに削除されます。この操作は取り消せません。"
            : "These items will be deleted immediately. You can’t undo this action.")
        try request.deletePermanently()
        XCTAssertEqual(try read("trashed"), "new")
        XCTAssertFalse(fm.fileExists(atPath: remote.path))
        XCTAssertFalse(fm.fileExists(atPath: folder.path))
    }

    func testTrashErrorsNeverOfferPermanentDeletion() throws {
        let pending = try file("pending")
        let failing = try file("failing")
        for error: Error in [CocoaError(.fileWriteNoPermission), POSIXError(.EIO), POSIXError(.ETIMEDOUT)] {
            XCTAssertThrowsError(try Ops.trash([pending, failing]) { url in
                if url == pending { throw CocoaError(.featureUnsupported) }
                throw error
            })
        }
        XCTAssertEqual(try read("pending"), "new")
        XCTAssertEqual(try read("failing"), "new")
    }

    func testTrashDoesNotDeleteReplacementDuringConfirmation() throws {
        let original = try file("item")
        let replacement = try file("other", "replacement")
        let request = try XCTUnwrap(Ops.trash([original]) { _ in throw CocoaError(.featureUnsupported) })
        try fm.moveItem(at: original, to: root.appendingPathComponent("original"))
        try fm.moveItem(at: replacement, to: original)
        XCTAssertThrowsError(try request.deletePermanently())
        XCTAssertEqual(try read("item"), "replacement")
    }

    func testSelfCopyAlwaysCreatesSibling() throws {
        let folder = try dir("tree")
        let leaf = try file("tree/file.txt")
        try Ops.copy([leaf], to: folder, policy: replace)
        try Ops.copy([folder], to: root, policy: replace)
        XCTAssertEqual(try read("tree/file.txt"), "new")
        XCTAssertEqual(try read("tree/file 2.txt"), "new")
        XCTAssertEqual(try read("tree 2/file.txt"), "new")
    }

    func testMissingSourcePreservesExistingFile() throws {
        let dst = try dir("dst")
        try file("dst/x", "old")
        XCTAssertThrowsError(try Ops.copy([root.appendingPathComponent("x")], to: dst, policy: replace))
        XCTAssertEqual(try read("dst/x"), "old")
    }

    func testFailedStagingPreservesBothSides() throws {
        let source = try dir("tree")
        let denied = try dir("tree/locked")
        try file("tree/locked/private")
        let dst = try dir("dst")
        _ = try dir("dst/tree")
        try file("dst/tree/old", "old")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path) }
        XCTAssertThrowsError(try Ops.move([source], to: dst, policy: replace))
        XCTAssertEqual(try read("dst/tree/old"), "old")
        XCTAssertTrue(fm.fileExists(atPath: source.path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dst.path), ["tree"])
    }

    func testAncestorReplacementRefused() throws {
        let inner = try dir("A/A")
        try file("A/A/file")
        XCTAssertThrowsError(try Ops.move([inner], to: root, policy: replace))
        XCTAssertThrowsError(try Ops.copy([inner], to: root, policy: replace))
        XCTAssertEqual(try read("A/A/file"), "new")
    }

    func testDescendantAndLinkRefusedBeforeWriting() throws {
        let other = try file("other")
        let folder = try dir("tree")
        let child = try dir("tree/sub")
        let link = root.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: child)
        for dest in [folder, child, link] {
            XCTAssertThrowsError(try Ops.copy([other, folder], to: dest, policy: replace))
            XCTAssertThrowsError(try Ops.move([other, folder], to: dest, policy: replace))
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: child.path), [])
        XCTAssertEqual(try read("other"), "new")
    }

    func testMoveParentAndChildOnce() throws {
        let tree = try dir("tree")
        let leaf = try file("tree/leaf")
        let dst = try dir("dst")
        try file("dst/leaf", "old")
        try Ops.move([leaf, tree], to: dst, policy: replace)
        XCTAssertEqual(try read("dst/leaf"), "old")
        XCTAssertEqual(try read("dst/tree/leaf"), "new")
    }

    func testReplacementAndMerge() throws {
        let dst = try dir("dst")
        let source = try file("a")
        try file("dst/a", "old")
        try Ops.copy([source], to: dst, policy: replace)
        XCTAssertEqual(try read("dst/a"), "new")
        let tree = try dir("tree")
        try file("tree/new")
        _ = try dir("dst/tree")
        try file("dst/tree/old")
        try Ops.copy([tree], to: dst, policy: replace)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dst.appendingPathComponent("tree").path), ["new"])
        let other = try dir("second/tree")
        try file("second/tree/b")
        try Ops.move([other], to: dst, policy: .init(applying: .merge))
        XCTAssertEqual(try read("dst/tree/b"), "new")
        XCTAssertEqual(try read("dst/tree/new"), "new")
        XCTAssertFalse(fm.fileExists(atPath: other.path))
    }

    func testOtherSourceInsideReplacementRefused() throws {
        let parent = try dir("dst")
        _ = try dir("dst/tree")
        let leaf = try file("dst/tree/leaf")
        let tree = try dir("src/tree")
        XCTAssertThrowsError(try Ops.move([tree, leaf], to: parent, policy: replace))
        XCTAssertEqual(try read("dst/tree/leaf"), "new")
        XCTAssertTrue(fm.fileExists(atPath: tree.path))
    }

    func testKeepBothAndDuplicateRespectBrokenLinks() throws {
        let dst = try dir("dst")
        let source = try file("a")
        try file("dst/a", "old")
        let broken = root.appendingPathComponent("dst/a 2")
        try fm.createSymbolicLink(atPath: broken.path, withDestinationPath: "missing")
        try Ops.copy([source], to: dst, policy: .init(applying: .keepBoth))
        XCTAssertEqual(try read("dst/a 3"), "new")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: broken.path), "missing")
        _ = try Ops.duplicate([source])
        XCTAssertEqual(try read(japanese ? "aのコピー" : "a copy"), "new")
    }

    func testLocalizedFileNamesAndDuplicateNumbering() throws {
        let folder = try Ops.newFolder(in: root)
        XCTAssertEqual(folder.lastPathComponent, japanese ? "名称未設定フォルダ" : "untitled folder")
        let original = try file("写真.txt")
        let copy = try XCTUnwrap(Ops.duplicate([original]).first)
        let second = try XCTUnwrap(Ops.duplicate([copy]).first)
        let third = try XCTUnwrap(Ops.duplicate([second]).first)
        XCTAssertEqual(copy.lastPathComponent, japanese ? "写真のコピー.txt" : "写真 copy.txt")
        XCTAssertEqual(second.lastPathComponent, japanese ? "写真のコピー2.txt" : "写真 copy 2.txt")
        XCTAssertEqual(third.lastPathComponent, japanese ? "写真のコピー3.txt" : "写真 copy 3.txt")
        let zip = try Ops.compress([(original, "写真.txt"), (folder, folder.lastPathComponent)], in: root)
        XCTAssertEqual(zip.lastPathComponent, japanese ? "アーカイブ.zip" : "Archive.zip")
    }

    func testChangedDestinationCannotBeReplaced() throws {
        let dest = try file("dest", "old")
        let previous = try Ops.EntryID.required(dest)
        let staged = try file("prepared")
        try fm.moveItem(at: dest, to: root.appendingPathComponent("saved"))
        try file("dest", "changed")
        XCTAssertThrowsError(try Ops.commit(staged, to: dest, replacing: previous))
        XCTAssertEqual(try read("dest"), "changed")
        XCTAssertEqual(try read("prepared"), "new")
    }

    func testBackupRollsBackWhenInstallFails() throws {
        let dest = try dir("dest")
        try file("dest/original")
        let missing = root.appendingPathComponent("missing")
        XCTAssertThrowsError(try Ops.replaceWithBackup(missing, to: dest))
        XCTAssertEqual(try read("dest/original"), "new")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: root.path), ["dest"])
    }

    func testMoveWithReplacement() throws {
        let dst = try dir("dst")
        let file = try file("a")
        try self.file("dst/a", "old")
        try Ops.move([file], to: dst, policy: replace)
        XCTAssertEqual(try read("dst/a"), "new")
        XCTAssertFalse(fm.fileExists(atPath: file.path))
    }

    func testCancelledDrop() async throws {
        let dst = try dir("dst")
        let source = try file("a")
        let plan = try XCTUnwrap(Ops.DropPlan([source], to: dst, forceCopy: false))
        XCTAssertFalse(plan.includesCopy)
        let cancellation = TransferCancellation()
        let job = await TransferJob(kind: .move, title: "test", cancellation: cancellation)
        let progress = TransferProgress(job: job, cancellation: cancellation)
        cancellation.cancel()
        XCTAssertThrowsError(try plan.perform(progress: progress)) { XCTAssertTrue($0 is Ops.Cancelled) }
        XCTAssertEqual(try read("a"), "new")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dst.path), [])
    }

    func testSingleLinkArchives() throws {
        _ = try dir("real")
        try file("real/private")
        for (i, target) in ["real", "real/private", "missing"].enumerated() {
            let link = root.appendingPathComponent("link-\(i)")
            try fm.createSymbolicLink(atPath: link.path, withDestinationPath: target)
            let archive = try Ops.compress([(link, link.lastPathComponent)], in: root)
            let out = try dir("out-\(i)")
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            task.arguments = ["-x", "-k", archive.path, out.path]
            try task.run()
            task.waitUntilExit()
            XCTAssertEqual(task.terminationStatus, 0)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: out.path), [link.lastPathComponent])
            XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: out.appendingPathComponent(link.lastPathComponent).path), target)
        }
    }

    func testServerHistoryMigration() async throws {
        try await MainActor.run {
            let name = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let old = "smb://user:secret%40test@host/share"
            let clean = "smb://user@host/share"
            defaults.set(old, forKey: "lastServerURL")
            defaults.set([old, clean], forKey: "savedServerURLs")
            let server = ServerConnection(defaults: defaults)
            XCTAssertEqual(server.lastURL, clean)
            XCTAssertEqual(defaults.string(forKey: "lastServerURL"), clean)
            server.save("user:example@host/folder")
            XCTAssertEqual(defaults.stringArray(forKey: "savedServerURLs"), [clean, "smb://user@host/folder"])
        }
    }
}
