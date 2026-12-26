import XCTest
@testable import RecipeCore

final class RecipeBackupTests: XCTestCase {
    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testBackupKeepsEverySlotEvenWhenNamesRepeatAndRoundTripsUnknownValues() throws {
        let store = RecipeBackupStore(root: try root())
        var doc = RecipeDocument(); doc.recipes = [Recipe(name: "Same"), Recipe(name: "Same")]
        doc.metadata["future"] = .object(["keep": .array([.bool(true), .null])])
        let url = try store.save(doc, kind: .download)
        XCTAssertEqual(try RecipeBackupStore.read(url), doc)
        XCTAssertTrue(try RecipeBackupStore.read(url).hasDuplicateNames)
        let entries = try store.entries()
        XCTAssertEqual(entries.map { $0.url.lastPathComponent }, [url.lastPathComponent])
        XCTAssertEqual(try RecipeBackupStore.read(entries[0].url), doc)
        XCTAssertEqual(entries.first?.kind, .download)
        #if os(Windows)
        XCTAssertTrue(WindowsStorage.isPrivate(url))
        #else
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        #endif
    }

    func testNeverOverwritesAnExistingRecoveryFileAndFailsOnUnwritableDestination() throws {
        let store = RecipeBackupStore(root: try root())
        var first = RecipeDocument(); first.recipes = [Recipe(name: "Original")]
        let url = try store.save(first, kind: .beforeUpload)
        XCTAssertThrowsError(try RecipeBackupStore.save(RecipeDocument(), to: url))
        XCTAssertEqual(try RecipeBackupStore.read(url), first)
        let blocked = store.root.appendingPathComponent("blocked")
        try Data("a file, not a directory".utf8).write(to: blocked)
        XCTAssertThrowsError(try RecipeBackupStore(root: blocked).save(first, kind: .beforeUpload))
    }

    func testBrowsingIncludesLegacyUploadFolderAndIgnoresSymlinksAndNonJSONFiles() throws {
        let store = RecipeBackupStore(root: try root())
        XCTAssertTrue(try store.entries().isEmpty)
        let url = store.root.appendingPathComponent("upload-snapshots/before-upload-legacy.json")
        try RecipeBackupStore.save(RecipeDocument(), to: url)
        let folder = url.deletingLastPathComponent()
        try Data().write(to: folder.appendingPathComponent("ignored.txt"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.json"), withDestinationURL: url)
        XCTAssertEqual(try store.entries().map { $0.url.lastPathComponent }, [url.lastPathComponent])
    }

    func testInvalidOrOversizedDocumentIsRejectedWithoutCreatingABackup() throws {
        let store = RecipeBackupStore(root: try root())
        var invalid = RecipeDocument(); invalid.recipes = [Recipe(name: " ")]
        XCTAssertThrowsError(try store.save(invalid, kind: .library))
        XCTAssertTrue(try store.entries().isEmpty)
        let huge = store.root.appendingPathComponent("huge.json")
        try Data(repeating: 32, count: RecipeDocument.maximumBytes + 1).write(to: huge)
        XCTAssertThrowsError(try RecipeBackupStore.read(huge))
    }
}
