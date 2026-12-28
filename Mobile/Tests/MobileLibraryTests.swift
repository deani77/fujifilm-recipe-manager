import XCTest
import RecipeCore
@testable import RecipeManagerMobile

final class MobileLibraryTests: XCTestCase {
    private func withLibrary(_ body: @MainActor (URL, MobileLibrary) throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("library.json")
        try await MainActor.run { try body(url, MobileLibrary(url: url)) }
    }

    func testCreatesEditsSearchesAndReloads() async throws {
        try await withLibrary { url, model in
            XCTAssertTrue(model.canSave)
            let original = Recipe(name: "Test Velvia")
            let id = try model.save(original, isNew: true)
            var draft = MobileRecipeDraft(original)
            draft.name = "Test Velvia V2"
            draft.values["filmSimulation"] = "Velvia"
            try model.save(draft.recipe(), isNew: false)
            XCTAssertEqual(model.document.recipes(matching: "velvia").first?.id, id)
            let reloaded = MobileLibrary(url: url)
            XCTAssertEqual(reloaded.document.recipes.first?.parameters["filmSimulation"], .string("Velvia"))
            XCTAssertEqual(reloaded.document.recipes.first?.name, "Test Velvia V2")
        }
    }

    func testDuplicateAndDeleteHaveRecovery() async throws {
        try await withLibrary { _, model in
            let recipe = Recipe(name: "Example")
            try model.save(recipe, isNew: true)
            let duplicateID = try model.duplicate(recipe)
            XCTAssertNotEqual(duplicateID, recipe.id)
            XCTAssertEqual(model.document.recipes.count, 2)
            try model.delete(recipe.id)
            XCTAssertEqual(model.document.recipes.map(\.id), [duplicateID])
            let backup = try XCTUnwrap(model.backups.entries().first { $0.kind == .library })
            XCTAssertEqual(try RecipeBackupStore.read(backup.url).recipes.count, 2)
        }
    }

    func testImportRoundTripAndConflictAreNonDestructive() async throws {
        try await withLibrary { url, model in
            var incoming = RecipeDocument()
            let record = try Recipe(fields: ["id": .string(UUID().uuidString), "name": .string("Example"),
                "parameters": .object(["filmSimulation": .string("Classic Chrome"), "futureSetting": .object(["v": .number(3)])]),
                "futureMetadata": .bool(true)])
            incoming.recipes = [record]
            try model.importDocument(incoming)
            try model.importDocument(incoming)
            XCTAssertEqual(model.document.recipes.count, 1)
            XCTAssertEqual(try RecipeDocument(data: model.exportData()).recipes.first, record)
            var edited = MobileRecipeDraft(record)
            edited.name = "Example"
            edited.notes = "Local notes"
            let updated = try edited.recipe()
            try model.save(updated, isNew: false)
            XCTAssertEqual(updated.parameters["futureSetting"], record.parameters["futureSetting"])
            XCTAssertEqual(updated.fields["futureMetadata"], .bool(true))
            let baseline = try Data(contentsOf: url)
            XCTAssertThrowsError(try model.importDocument(incoming))
            XCTAssertEqual(try Data(contentsOf: url), baseline)
            XCTAssertEqual(model.document.recipes.first?.fields["notes"], .string("Local notes"))
            XCTAssertTrue(try model.backups.entries().contains { $0.kind == .imported })
        }
    }

    func testStaleWriterAndInvalidNewRecipeLeaveDiskUnchanged() async throws {
        try await withLibrary { url, model in
            let other = MobileLibrary(url: url)
            try other.save(Recipe(name: "Outside edit"), isNew: true)
            XCTAssertThrowsError(try model.save(Recipe(name: "Stale edit"), isNew: true))
            XCTAssertTrue(model.document.recipes.isEmpty)
            model.reload()
            let baseline = try Data(contentsOf: url)
            XCTAssertThrowsError(try model.save(Recipe(name: ""), isNew: true))
            XCTAssertEqual(try Data(contentsOf: url), baseline)
            XCTAssertEqual(model.document.recipes.map(\.name), ["Outside edit"])
        }
    }

    func testInvalidLibraryBlocksWritesAndExport() async throws {
        try await withLibrary { url, model in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let invalid = Data("not a recipe document".utf8)
            try invalid.write(to: url)
            model.reload()
            XCTAssertFalse(model.canSave)
            XCTAssertThrowsError(try model.save(Recipe(name: "Do not overwrite"), isNew: true))
            XCTAssertThrowsError(try model.exportData())
            XCTAssertEqual(try Data(contentsOf: url), invalid)
        }
    }
}
