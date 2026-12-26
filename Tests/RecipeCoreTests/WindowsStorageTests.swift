#if os(Windows)
import XCTest
@testable import RecipeCore

final class WindowsStorageTests: XCTestCase {
    private func root() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testHeldPersistentLockReturnsConflictAndCanBeReused() throws {
        let dir = try root()
        let url = dir.appendingPathComponent("library.json")
        let lock = url.appendingPathExtension("lock")
        let repo = LibraryRepository(url: url)
        _ = try repo.load()
        try WindowsStorage.withLock(lock) {
            XCTAssertThrowsError(try LibraryRepository(url: url).load()) { error in
                guard case LibraryError.conflict = error else {
                    return XCTFail("Expected conflict, got \(error)")
                }
            }
            XCTAssertThrowsError(try repo.save(RecipeDocument()))
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: lock.path))
        try repo.save(RecipeDocument())
        _ = try LibraryRepository(url: url).load()
        XCTAssertTrue(FileManager.default.fileExists(atPath: lock.path))
    }

    func testPrivateBackupRejectsExistingFileAndSymlinkParent() throws {
        let dir = try root()
        let target = dir.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let link = dir.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let indirect = link.appendingPathComponent("indirect.json")
        XCTAssertThrowsError(try RecipeBackupStore.save(RecipeDocument(), to: indirect))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.appendingPathComponent("indirect.json").path))
        let original = target.appendingPathComponent("private.json")
        try RecipeBackupStore.save(RecipeDocument(), to: original)
        let data = try Data(contentsOf: original)
        XCTAssertTrue(WindowsStorage.isPrivate(original))
        let ordinary = target.appendingPathComponent("ordinary.json")
        try data.write(to: ordinary)
        XCTAssertFalse(WindowsStorage.isPrivate(ordinary))
        let fileLink = target.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: original)
        XCTAssertThrowsError(try RecipeBackupStore.save(RecipeDocument(), to: fileLink))
        XCTAssertEqual(try Data(contentsOf: original), data)
        XCTAssertFalse(WindowsStorage.isPrivate(fileLink))
    }

    func testFailedPreviousCopyLeavesOriginalIntact() throws {
        let url = try root().appendingPathComponent("library.json")
        let repo = LibraryRepository(url: url)
        var doc = try repo.load()
        doc.recipes.append(Recipe(name: "One"))
        try repo.save(doc)
        let original = try Data(contentsOf: url)
        try FileManager.default.createDirectory(at: url.appendingPathExtension("previous"), withIntermediateDirectories: false)
        doc.recipes[0].name = "Changed"
        XCTAssertThrowsError(try repo.save(doc))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testNewDirectoriesHavePrivateInheritableACLs() throws {
        let dir = try root()
        let outer = dir.appendingPathComponent("new")
        let inner = outer.appendingPathComponent("backups")
        let path = inner.appendingPathComponent("test.json")
        try RecipeBackupStore.save(RecipeDocument(), to: path)
        XCTAssertTrue(WindowsStorage.isPrivateDirectory(outer))
        XCTAssertTrue(WindowsStorage.isPrivateDirectory(inner))
        XCTAssertTrue(WindowsStorage.isPrivate(path))
        XCTAssertFalse(WindowsStorage.isPrivateDirectory(dir))
    }

    func testHeldAncestorCannotBeRenamedThenCanBeRenamedAfterUnlock() throws {
        let dir = try root()
        let child = dir.appendingPathComponent("child")
        let moved = dir.appendingPathComponent("moved")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
        let lock = child.appendingPathComponent("library.json.lock")
        try WindowsStorage.withLock(lock) {
            XCTAssertThrowsError(try FileManager.default.moveItem(at: child, to: moved))
            XCTAssertTrue(FileManager.default.fileExists(atPath: child.path))
        }
        try FileManager.default.moveItem(at: child, to: moved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.appendingPathComponent("library.json.lock").path))
    }

    func testRepositoryAndPreviousRejectLinksWithoutModifyingTarget() throws {
        let dir = try root()
        let real = dir.appendingPathComponent("real.json")
        let data = try RecipeDocument().encoded()
        try data.write(to: real)
        let alias = dir.appendingPathComponent("alias.json")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        XCTAssertThrowsError(try LibraryRepository(url: alias).load())
        let url = dir.appendingPathComponent("library.json")
        let repo = LibraryRepository(url: url)
        _ = try repo.load()
        try repo.save(RecipeDocument())
        try FileManager.default.createSymbolicLink(at: url.appendingPathExtension("previous"), withDestinationURL: real)
        var changed = RecipeDocument(); changed.recipes = [Recipe(name: "Change")]
        XCTAssertThrowsError(try repo.save(changed))
        XCTAssertEqual(try Data(contentsOf: real), data)
        XCTAssertEqual(try RecipeDocument(data: Data(contentsOf: url)), RecipeDocument())
    }


    func testIndependentProcessCannotOpenHeldLockThenCanOpen() throws {
        let dir = try root()
        let lock = dir.appendingPathComponent("library.json.lock")
        func attempt() throws -> Int32 {
            let process = Process()
            let windows = try XCTUnwrap(ProcessInfo.processInfo.environment["SystemRoot"])
            process.executableURL = URL(fileURLWithPath: windows)
                .appendingPathComponent("System32/WindowsPowerShell/v1.0/powershell.exe")
            process.arguments = ["-NoProfile", "-NonInteractive", "-Command",
                "try { $f=[IO.File]::Open($env:RECIPE_TEST_LOCK,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None); $f.Dispose(); exit 0 } catch [IO.IOException] { exit 11 } catch { exit 12 }"]
            var env = ProcessInfo.processInfo.environment
            env["RECIPE_TEST_LOCK"] = lock.path.replacingOccurrences(of: "/", with: "\\")
            if env["RECIPE_TEST_LOCK"]?.hasPrefix("\\") == true { env["RECIPE_TEST_LOCK"]?.removeFirst() }
            process.environment = env
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }
        try WindowsStorage.withLock(lock) { XCTAssertEqual(try attempt(), 11) }
        XCTAssertEqual(try attempt(), 0)
    }

    func testHardLinkedLibraryRejected() throws {
        let dir = try root()
        let original = dir.appendingPathComponent("original.json")
        let linked = dir.appendingPathComponent("linked.json")
        let bytes = try RecipeDocument().encoded()
        try bytes.write(to: original)
        try FileManager.default.linkItem(at: original, to: linked)
        XCTAssertThrowsError(try LibraryRepository(url: linked).load())
        XCTAssertEqual(try Data(contentsOf: original), bytes)
    }

}
#endif
