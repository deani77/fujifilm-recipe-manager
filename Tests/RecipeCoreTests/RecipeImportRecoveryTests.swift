import Foundation
import XCTest
@testable import RecipeCore

/// Exercises the shared document, backup and persistence APIs with synthetic data only.
final class RecipeImportRecoveryTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testMalformedImportFilesAreRejectedWithoutChangingLibraryCopies() throws {
        let root = try temporaryRoot()
        let repo = LibraryRepository(url: root.appendingPathComponent("library.json"))
        var library = try repo.load()
        library.recipes = [Recipe(name: "Original")]
        try repo.save(library)
        library.recipes.append(Recipe(name: "Existing"))
        try repo.save(library)
        let previous = repo.url.appendingPathExtension("previous")
        let liveBytes = try Data(contentsOf: repo.url)
        let previousBytes = try Data(contentsOf: previous)

        let valid = #"{"id":"00000000-0000-0000-0000-000000000001","name":"New","parameters":{}}"#
        let malformed: [(String, String)] = [
            ("truncated", #"{"schemaVersion":1,"recipes":["#),
            ("wrong root", "[]"),
            ("missing recipes", #"{"schemaVersion":1}"#),
            ("non-array recipes", #"{"schemaVersion":1,"recipes":{}}"#),
            ("fractional version", #"{"schemaVersion":0.5,"recipes":[]}"#),
            ("mixed v0 fields", #"{"schemaVersion":0,"recipes":[{"id":"00000000-0000-0000-0000-000000000001","name":"New","settings":{},"parameters":{}}]}"#),
            ("invalid UUID after valid record", #"{"schemaVersion":1,"recipes":[\#(valid),{"id":"bad","name":"Invalid","parameters":{}}]}"#),
            ("blank name", #"{"schemaVersion":1,"recipes":[{"id":"00000000-0000-0000-0000-000000000001","name":"  ","parameters":{}}]}"#),
            ("non-object parameters", #"{"schemaVersion":1,"recipes":[{"id":"00000000-0000-0000-0000-000000000001","name":"New","parameters":[]}]}"#),
            ("duplicate raw UUID", #"{"schemaVersion":1,"recipes":[\#(valid),\#(valid)]}"#)
        ]
        for (label, json) in malformed {
            let incoming = root.appendingPathComponent("incoming.json")
            let bytes = Data(json.utf8)
            try bytes.write(to: incoming)
            // The actual file reader used for imports must reject the complete document.
            XCTAssertThrowsError(try RecipeBackupStore.read(incoming), label)
            XCTAssertThrowsError(try repo.save(library.merging(RecipeBackupStore.read(incoming))), label)
            XCTAssertEqual(try Data(contentsOf: incoming), bytes, label)
            XCTAssertEqual(try Data(contentsOf: repo.url), liveBytes, label)
            XCTAssertEqual(try Data(contentsOf: previous), previousBytes, label)
        }
        XCTAssertEqual(try repo.load(), library)
    }

    func testDeletedRecipeCanBeRecoveredThroughBackupAndMergeWithOriginalIdentity() throws {
        let root = try temporaryRoot()
        let repo = LibraryRepository(url: root.appendingPathComponent("library.json"))
        let store = RecipeBackupStore(root: root.appendingPathComponent("backups"))
        var original = try repo.load()
        let survivor = Recipe(name: "Keep")
        var removed = Recipe(name: "Recover")
        removed.parameters = ["highlight": .number(Decimal(string: "-1.5")!),
                              "futureParameter": .object(["values": .array([.bool(true), .null])])]
        removed[text: "author"] = "Synthetic author"
        original.metadata["futureRoot"] = .object(["keep": .string("yes")])
        original.recipes = [survivor, removed]
        try repo.save(original)

        let snapshot = try store.save(original, kind: .library)
        let snapshotBytes = try Data(contentsOf: snapshot)
        var afterDeletion = original
        afterDeletion.recipes.removeAll { $0.id == removed.id }
        try repo.save(afterDeletion)
        let deletionBytes = try Data(contentsOf: repo.url)

        let recovered = try RecipeBackupStore.read(snapshot)
        let candidate = try afterDeletion.merging(recovered, resolve: { _, _ in
            XCTFail("An identical surviving recipe must not require a conflict decision")
            return .cancel
        })
        XCTAssertEqual(candidate, original)
        try repo.save(candidate)
        XCTAssertEqual(try repo.load(), original)
        XCTAssertEqual(try Data(contentsOf: snapshot), snapshotBytes)
        XCTAssertEqual(try Data(contentsOf: repo.url.appendingPathExtension("previous")), deletionBytes)
        let entries = try store.entries()
        XCTAssertEqual(entries.map { $0.url.lastPathComponent }, [snapshot.lastPathComponent])
        XCTAssertEqual(entries.first?.kind, .library)
        XCTAssertEqual(try RecipeBackupStore.read(XCTUnwrap(entries.first).url), original)
    }

    func testCorruptRecoveryFileDoesNotPreventReadingAnIntactBackup() throws {
        let root = try temporaryRoot()
        let store = RecipeBackupStore(root: root.appendingPathComponent("backups"))
        let repo = LibraryRepository(url: root.appendingPathComponent("library.json"))
        var library = try repo.load()
        library.recipes = [Recipe(name: "Saved")]
        try repo.save(library)
        let liveBytes = try Data(contentsOf: repo.url)
        let intact = try store.save(library, kind: .library)
        let intactBytes = try Data(contentsOf: intact)
        let damaged = try store.save(library, kind: .library)
        let damagedBytes = Data(#"{"schemaVersion":1,"recipes":["#.utf8)
        try damagedBytes.write(to: damaged)
        let entries = try store.entries()
        XCTAssertEqual(Set(entries.map { $0.url.lastPathComponent }), Set([intact.lastPathComponent, damaged.lastPathComponent]))
        XCTAssertTrue(entries.allSatisfy { $0.kind == .library })

        XCTAssertThrowsError(try RecipeBackupStore.read(damaged))
        XCTAssertEqual(try RecipeBackupStore.read(intact), library)
        XCTAssertEqual(try Data(contentsOf: intact), intactBytes)
        XCTAssertEqual(try Data(contentsOf: damaged), damagedBytes)
        XCTAssertEqual(try Data(contentsOf: repo.url), liveBytes)
    }

    func testFailedPreviousCopyLeavesLiveLibraryIntactAndAllowsRetry() throws {
        let root = try temporaryRoot()
        let repo = LibraryRepository(url: root.appendingPathComponent("library.json"))
        var library = try repo.load()
        library.recipes = [Recipe(name: "Original")]
        try repo.save(library)
        let liveBytes = try Data(contentsOf: repo.url)
        let previous = repo.url.appendingPathExtension("previous")
        // A nonempty directory blocks the atomic previous-copy write, without chmod or root assumptions.
        try FileManager.default.createDirectory(at: previous, withIntermediateDirectories: false)
        let marker = previous.appendingPathComponent("marker")
        try Data("keep".utf8).write(to: marker)
        var edited = library
        edited.recipes[0].name = "Edited"
        XCTAssertThrowsError(try repo.save(edited))
        XCTAssertEqual(try Data(contentsOf: repo.url), liveBytes)
        XCTAssertEqual(try Data(contentsOf: marker), Data("keep".utf8))

        try FileManager.default.removeItem(at: previous)
        try repo.save(edited)
        XCTAssertEqual(try repo.load(), edited)
        XCTAssertEqual(try Data(contentsOf: previous), liveBytes)
    }
}
