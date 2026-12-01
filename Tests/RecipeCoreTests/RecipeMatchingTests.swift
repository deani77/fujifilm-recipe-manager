import XCTest
@testable import RecipeCore

final class RecipeMatchingTests: XCTestCase {
    private func document(_ recipes: [Recipe]) -> RecipeDocument {
        var doc = RecipeDocument(); doc.recipes = recipes; return doc
    }
    private func recipe(_ name: String, color: Int = 0) -> Recipe {
        var recipe = Recipe(name: name); recipe.parameters = ["color": .number(Decimal(color))]; return recipe
    }

    func testManualSaveRejectsDuplicateNamesButAllowsEditingTheSameEntry() throws {
        let saved = recipe("Morning Walk")
        let doc = document([saved])
        XCTAssertThrowsError(try doc.saving(recipe("  MORNING WALK\n")))
        var edited = saved; edited.parameters["color"] = .number(2)
        XCTAssertEqual(try doc.saving(edited).recipes, [edited])
        XCTAssertThrowsError(try doc.saving(Recipe(name: " ")))
        XCTAssertEqual(recipe("Café").nameKey, recipe("CAFE\u{301}").nameKey)
        XCTAssertNotEqual(recipe("Café").nameKey, recipe("Cafe").nameKey)
        XCTAssertNotEqual(recipe("Blue Hour").nameKey, recipe("Blue  Hour").nameKey)
    }

    func testRepeatedImportRecognizesNamesAndIDsWithoutChangingTheOriginalEntry() throws {
        let saved = recipe("Morning Walk")
        let doc = document([saved])
        let incoming = document([recipe(" morning WALK ")])
        XCTAssertEqual(try doc.merging(incoming), doc)
        XCTAssertEqual(try doc.merging(doc), doc)
        XCTAssertFalse(try doc.merging(incoming).hasDuplicateNames)
    }

    func testChangedSettingsRequireAChoiceAndKeepTheLibraryID() throws {
        let saved = recipe("Morning Walk")
        let incoming = recipe("MORNING WALK", color: 2)
        let doc = document([saved]); let source = document([incoming])
        XCTAssertThrowsError(try doc.merging(source))
        XCTAssertEqual(try doc.merging(source, resolve: { _, _ in .keepExisting }), doc)
        let result = try doc.merging(source, resolve: { old, new in
            XCTAssertEqual(old, saved); XCTAssertEqual(new, incoming); return .useIncoming
        })
        XCTAssertEqual(result.recipes.count, 1)
        XCTAssertEqual(result.recipes[0].id, saved.id)
        XCTAssertEqual(result.recipes[0].parameters, incoming.parameters)
        XCTAssertEqual(doc.recipes, [saved])
    }

    func testCancelDiscardsEarlierAdditionsAndChoicesInTheSameBatch() throws {
        let saved = recipe("Existing")
        let doc = document([saved])
        let source = document([recipe("New"), recipe("Existing", color: 1)])
        XCTAssertThrowsError(try doc.merging(source, resolve: { _, _ in .cancel })) { error in
            guard case LibraryError.cancelled = error else { return XCTFail("Expected cancellation") }
        }
        XCTAssertEqual(doc.recipes, [saved])
    }

    func testDuplicateNamesInsideOldLibrariesAndIncomingDocumentsAreResolvedExplicitly() throws {
        let old = document([recipe("Same"), recipe("same", color: 1), recipe("Other")])
        let loaded = try RecipeDocument(data: old.encoded())
        XCTAssertTrue(loaded.hasDuplicateNames)
        XCTAssertEqual(loaded.recipes.count, 3)
        XCTAssertThrowsError(try loaded.merging(RecipeDocument()))
        let unique = try loaded.resolvingDuplicateNames(resolve: { _, _ in .useIncoming })
        XCTAssertEqual(unique.recipes.count, 2)
        XCTAssertEqual(unique.recipes[0].id, old.recipes[0].id)
        XCTAssertEqual(unique.recipes[0].parameters["color"], .number(1))
        XCTAssertFalse(unique.hasDuplicateNames)
        XCTAssertEqual(try RecipeDocument().merging(old, resolve: { _, _ in .keepExisting }).recipes.count, 2)
        XCTAssertEqual(loaded.recipes.count, 3)
    }

    func testUnknownMetadataAndRawCameraChangesCannotBeSilentlyDiscarded() throws {
        let saved = recipe("Same")
        var fields = recipe("Same").fields
        fields["futureMetadata"] = .object(["keep": .bool(true)])
        let changed = try Recipe(fields: fields)
        XCTAssertThrowsError(try document([saved]).merging(document([changed])))
        let adopted = try document([saved]).merging(document([changed]), resolve: { _, _ in .useIncoming })
        XCTAssertEqual(adopted.recipes[0].fields["futureMetadata"], fields["futureMetadata"])
        var cameraFields = saved.fields
        cameraFields["cameraImport"] = .object(["rawPropertiesLEHex": .object(["0xD192": .string("0100")])])
        let first = try Recipe(fields: cameraFields)
        cameraFields["cameraImport"] = .object(["rawPropertiesLEHex": .object(["0xD192": .string("0200")])])
        XCTAssertFalse(first.hasSameContent(as: try Recipe(fields: cameraFields)))
    }

    func testRepeatedCameraDownloadIgnoresTimestampAndSlotButPreservesRawSettings() throws {
        let identity = CameraIdentity(manufacturer: "FUJIFILM", model: "X-M5", firmware: "1.30", advertisedPropertyCount: 1)
        let values: [FujifilmBankProperty: Data] = [.name: Data([0]), .filmSimulation: Data([11,0])]
        let downloaded = try CameraRecipeDocument.make(identity: identity, banks: [.init(bank: 1, values: values, unsupported: [])])
        var fields = downloaded.recipes[0].fields
        var camera = fields["cameraImport"]!.object!
        camera["bank"] = .number(4); camera["importedAt"] = .string("a later date")
        fields["cameraImport"] = .object(camera)
        fields["name"] = .string(downloaded.recipes[0].name)
        fields["notes"] = .string("Imported from X-M5 C4. Compare these provisional display values with the camera menus. Raw values are retained in the JSON export. This is not a full settings backup.")
        XCTAssertEqual(try downloaded.merging(document([try Recipe(fields: fields)])), downloaded)
    }

    func testIncomingIDCannotOverwriteAnotherEntryWithTheSameName() throws {
        let one = recipe("One"); let two = recipe("Two")
        var confusing = one; confusing.name = two.name
        XCTAssertThrowsError(try document([one,two]).merging(document([confusing]), resolve: { _, _ in
            XCTFail("Ambiguous identity must not ask for an overwrite"); return .useIncoming
        }))
    }

    func testDuplicateActionChoosesAnUnusedName() {
        let saved = recipe("Morning")
        let doc = document([saved, recipe("MORNING COPY"), recipe("Morning copy 2")])
        let copy = doc.duplicating(saved)
        XCTAssertEqual(copy.name, "Morning copy 3")
        XCTAssertNotEqual(copy.id, saved.id)
        XCTAssertEqual(copy.parameters, saved.parameters)
    }
}
