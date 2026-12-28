import XCTest
@testable import RecipeCore

final class CameraUploadTests: XCTestCase {
    private let identity = CameraIdentity(manufacturer:"FUJIFILM",model:"X-M5",firmware:"1.30",advertisedPropertyCount:61)
    private func recipe(_ parameters: [String:JSONValue] = [:]) -> Recipe {
        var recipe = Recipe(name:"New Look"); recipe.parameters = parameters; return recipe
    }

    func testNameAndSettingsValidationBeforeCameraAccess() throws {
        for name in ["", "   ", String(repeating:"A",count:26), "Café", "Line\nBreak", "Emoji 📷"] {
            var r = recipe(); r.name = name
            XCTAssertThrowsError(try CameraUploadPlanner.validateRecipe(r))
        }
        var r = recipe(); r.name = String(repeating:"A",count:25)
        XCTAssertNoThrow(try CameraUploadPlanner.validateRecipe(r))
        for parameters: [String:JSONValue] in [
            ["highlight":.number(Decimal(string:"-2.5")!)], ["color":.number(Decimal(string:"1.5")!)],
            ["whiteBalance":.string("Unknown")], ["filmSimulation":.string("Future Simulation")],
            ["smoothSkin":.string("Strong")], ["clarity":.object([:])]
        ] { XCTAssertThrowsError(try CameraUploadPlanner.validateRecipe(recipe(parameters))) }
    }

    func testEditorReportsDependenciesBeforeADeviceIsConnectedWithoutMutatingValues() {
        let manual = recipe(["filmSimulation": .string("Acros"), "color": .number(2),
                             "whiteBalance": .string("Daylight"), "colorTemperature": .number(5300),
                             "dynamicRangePriority": .string("Strong"), "highlight": .number(-1)])
        let original = manual
        let issues = CameraUploadPlanner.editingIssues(manual)
        XCTAssertTrue(issues.contains { $0.contains("Inactive settings") && $0.contains("Color") && $0.contains("Highlight") })
        XCTAssertTrue(issues.contains { $0.contains("both white-balance shifts") })
        XCTAssertTrue(issues.contains { $0.contains("Kelvin value") })
        XCTAssertEqual(manual, original)
        var corrected = manual
        for key in RecipeParameter.inactiveUploadKeys(values: corrected.parameters.mapValues(\.displayText)) {
            corrected.parameters.removeValue(forKey: key)
        }
        corrected.parameters["wbShiftRed"] = .number(0); corrected.parameters["wbShiftBlue"] = .number(0)
        XCTAssertTrue(CameraUploadPlanner.editingIssues(corrected).isEmpty)
        XCTAssertFalse(CameraUploadPlanner.editingIssues(recipe(["highlight": .number(-1)])).isEmpty)
        XCTAssertFalse(CameraUploadPlanner.editingIssues(recipe(["grainStrength": .string("Weak")])).isEmpty)
    }

    func testInvalidSlotsAndDependencyConflicts() throws {
        let camera = SimulatedCamera()
        for slot: UInt16 in [0,5,7,65535] {
            XCTAssertThrowsError(try CameraUploadPlanner.prepare(recipe:recipe(),target:slot,baseline:camera.snapshots))
        }
        for parameters: [String:JSONValue] in [
            ["whiteBalance":.string("Daylight")],
            ["colorTemperature":.number(5300)],
            ["dynamicRangePriority":.string("Strong"),"highlight":.number(-1)],
            ["filmSimulation":.string("Acros"),"color":.number(2)]
        ] { XCTAssertThrowsError(try CameraUploadPlanner.prepare(recipe:recipe(parameters),target:1,baseline:camera.snapshots)) }
    }

    func testSuccessfulChosenSlotNameNumericEncodingAndUnrelatedPreservation() async throws {
        let camera = SimulatedCamera()
        let baseline = camera.snapshots
        let r = recipe(["highlight":.number(Decimal(string:"-1.5")!),"highISONoiseReduction":.number(-4)])
        let preview = try CameraUploadPlanner.prepare(recipe:r,target:3,baseline:baseline)
        XCTAssertEqual(preview.existingName,"Old C3")
        XCTAssertEqual(preview.incomingName,"New Look")
        var saved = false
        try await CameraBankWriter.upload(preview,identity:identity,saveBaseline: { banks in
            XCTAssertEqual(banks,baseline); saved = true
        }) { command in
            if case .write = command { XCTAssertTrue(saved) }
            return try camera.exchange(command)
        }
        XCTAssertEqual(camera.selector,2)
        XCTAssertEqual(camera.recipeWrites.map(\.0),[3,3,3])
        XCTAssertEqual(camera.banks[3]?[.highlight],SimulatedCamera.word(UInt16(bitPattern:-15)))
        XCTAssertEqual(camera.banks[3]?[.highISONoiseReduction],SimulatedCamera.word(0x8000))
        XCTAssertEqual(try FujifilmPropertyValue.decode(camera.banks[3]![.name]!,for:.name),.name("New Look"))
        for bank in [UInt16(1),2,4] { XCTAssertEqual(camera.banks[bank],baseline.first { $0.bank == bank }?.values) }
        let command = try CameraTransferCommand.write(camera.recipeWrites[0].1).encoded(transaction:7)
        XCTAssertEqual(command.command,Data([16,0,0,0,1,0,0x16,0x10,7,0,0,0,0x8D,0xD1,0,0]))
        XCTAssertEqual(command.outData,SimulatedCamera.name("New Look"))
    }

    func testEveryDestinationAndOriginalSelectorRoundTripPreservesAllBanks() async throws {
        for original: UInt16 in 1...4 {
            for target: UInt16 in 1...4 {
                let camera = SimulatedCamera()
                camera.selector = original
                // Distinct values expose accidental copying between banks.
                for slot: UInt16 in 1...4 { camera.banks[slot]![.clarity] = SimulatedCamera.word((slot - 1) * 10) }
                let baseline = camera.snapshots
                var saves = 0
                let incoming = recipe(["clarity": .number(-1)])
                let preview = try CameraUploadPlanner.prepare(recipe: incoming, target: target, baseline: baseline)
                try await CameraBankWriter.upload(preview, identity: identity, saveBaseline: { banks in
                    XCTAssertEqual(banks, baseline); saves += 1
                }) { try camera.exchange($0) }
                XCTAssertEqual(camera.selector, original)
                XCTAssertEqual(try FujifilmPropertyValue.decode(camera.banks[target]![.name]!, for: .name), .name("New Look"))
                XCTAssertEqual(camera.recipeWrites.count, 2)
                XCTAssertTrue(camera.recipeWrites.allSatisfy { $0.0 == target })
                XCTAssertEqual(camera.banks[target]?[.clarity], SimulatedCamera.word(UInt16(bitPattern: -10)))
                for slot: UInt16 in 1...4 where slot != target {
                    XCTAssertEqual(camera.banks[slot], baseline[Int(slot - 1)].values)
                }

                let testState = camera.snapshots
                var restoration = recipe(["clarity": .number(Decimal(target - 1))])
                restoration.name = "Old C\(target)"
                let restore = try CameraUploadPlanner.prepare(recipe: restoration, target: target, baseline: testState)
                try await CameraBankWriter.upload(restore, identity: identity, saveBaseline: { banks in
                    XCTAssertEqual(banks, testState); saves += 1
                }) { try camera.exchange($0) }
                XCTAssertEqual(camera.recipeWrites.count, 4)
                XCTAssertEqual(saves, 2)
                XCTAssertEqual(camera.selector, original)
                XCTAssertTrue(camera.recipeWrites.allSatisfy { $0.0 == target })
                XCTAssertEqual(camera.snapshots, baseline, "Round trip target C\(target), original C\(original)")
            }
        }
    }

    func testEnumSettingsPreserveWireValuesAcrossUploadAndDownload() async throws {
        let camera = SimulatedCamera()
        let parameters: [String: JSONValue] = [
            "filmSimulation": .string("Reala Ace"), "dynamicRange": .string("DR400"),
            "dynamicRangePriority": .string("Off"), "whiteBalance": .string("Auto Ambience Priority"),
            "colorChrome": .string("Weak"), "colorChromeBlue": .string("Strong"),
            "wbShiftRed": .number(0), "wbShiftBlue": .number(0)
        ]
        let preview = try CameraUploadPlanner.prepare(recipe: recipe(parameters), target: 1, baseline: camera.snapshots)
        try await CameraBankWriter.upload(preview, identity: identity, saveBaseline: { _ in }) { try camera.exchange($0) }
        let expected: [FujifilmBankProperty: UInt16] = [
            .filmSimulation: 20, .dynamicRange: 400, .dynamicRangePriority: 0,
            .whiteBalance: 0x8021, .colorChrome: 2, .colorChromeBlue: 3
        ]
        for (property, code) in expected {
            XCTAssertEqual(camera.banks[1]?[property], SimulatedCamera.word(code))
        }
        let downloaded = try CameraRecipeDocument.make(identity: identity, banks: camera.snapshots).recipes[0]
        for (key, value) in parameters {
            XCTAssertEqual(downloaded.parameters[key], value)
        }
    }

    func testGrainOffUsesReconstructionAndVerifiesRememberedSize() async throws {
        let camera = SimulatedCamera()
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(["grainStrength":.string("Off"),"grainSize":.string("Large")]),target:4,baseline:camera.snapshots)
        try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in }) { try camera.exchange($0) }
        let grain = camera.recipeWrites.map(\.1).filter { $0.property == .grain }
        XCTAssertEqual(grain.map(\.data),[SimulatedCamera.word(5),SimulatedCamera.word(1)])
        XCTAssertEqual(camera.banks[4]?[.grain],SimulatedCamera.word(7))
    }

    func testWhiteBalanceAndKelvinPrecedeBothExplicitShifts() async throws {
        let camera = SimulatedCamera()
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(["whiteBalance":.string("Color temperature"),"colorTemperature":.number(5300),"wbShiftRed":.number(0),"wbShiftBlue":.number(0)]),target:1,baseline:camera.snapshots)
        try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in }) { try camera.exchange($0) }
        XCTAssertEqual(camera.recipeWrites.map { $0.1.property },[.name,.whiteBalance,.kelvin,.wbShiftRed,.wbShiftBlue])
    }

    func testPriorityOffPrecedesDependentValues() async throws {
        let camera = SimulatedCamera(); camera.banks[1]![.dynamicRangePriority] = SimulatedCamera.word(2)
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(["dynamicRangePriority":.string("Off"),"dynamicRange":.string("DR400"),"highlight":.number(-1)]),target:1,baseline:camera.snapshots)
        try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in }) { try camera.exchange($0) }
        XCTAssertEqual(camera.recipeWrites.map { $0.1.property },[.name,.dynamicRangePriority,.dynamicRange,.highlight])
    }

    func testStalePreviewAndSnapshotFailureNeverWriteRecipes() async throws {
        let camera = SimulatedCamera()
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(),target:1,baseline:camera.snapshots)
        camera.banks[4]![.clarity] = SimulatedCamera.word(10)
        do {
            try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in XCTFail("Stale preview") }) { try camera.exchange($0) }
            XCTFail("Expected stale preview refusal")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed since preview")) }
        XCTAssertTrue(camera.recipeWrites.isEmpty); XCTAssertEqual(camera.selector,2)
        let refreshed = try CameraUploadPlanner.prepare(recipe:recipe(),target:1,baseline:camera.snapshots)
        do {
            try await CameraBankWriter.upload(refreshed,identity:identity,saveBaseline:{ _ in throw CameraImportError.invalid("Disk full") }) { try camera.exchange($0) }
            XCTFail("Expected snapshot failure")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Disk full")) }
        XCTAssertTrue(camera.recipeWrites.isEmpty); XCTAssertEqual(camera.selector,2)
    }

    func testRefusedWriteStopsAndRestoresSelectorWithoutRollback() async throws {
        let camera = SimulatedCamera(); camera.failProperty = .highlight
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(["highlight":.number(-1),"shadow":.number(1)]),target:3,baseline:camera.snapshots)
        do {
            try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in }) { try camera.exchange($0) }
            XCTFail("Expected partial write failure")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("partially changed"))
            XCTAssertTrue(error.localizedDescription.contains("original selector restored"))
        }
        XCTAssertEqual(camera.recipeWrites.map { $0.1.property },[.name,.highlight])
        XCTAssertEqual(camera.selector,2)
        XCTAssertEqual(try FujifilmPropertyValue.decode(camera.banks[3]![.name]!,for:.name),.name("New Look"))
    }

    func testIgnoredWriteReadbackStopsFurtherWrites() async throws {
        let camera = SimulatedCamera(); camera.ignoreProperty = .name
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(["sharpness":.number(2)]),target:1,baseline:camera.snapshots)
        do {
            try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in }) { try camera.exchange($0) }
            XCTFail("Expected readback failure")
        } catch { XCTAssertTrue(error.localizedDescription.contains("did not read back")) }
        XCTAssertEqual(camera.recipeWrites.count,1); XCTAssertEqual(camera.selector,2)
    }

    func testWrongSelectorNeverReceivesRecipeWrite() async throws {
        let camera = SimulatedCamera()
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(),target:3,baseline:camera.snapshots)
        do {
            try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in camera.ignoreTargetSelect = 3 }) { try camera.exchange($0) }
            XCTFail("Expected wrong-selector refusal")
        } catch { XCTAssertTrue(error.localizedDescription.contains("selector changed")) }
        XCTAssertTrue(camera.recipeWrites.isEmpty); XCTAssertEqual(camera.selector,2)
    }

    func testUnrelatedBankChangeFailsFinalVerification() async throws {
        let camera = SimulatedCamera(); camera.mutateOtherBank = true
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(),target:3,baseline:camera.snapshots)
        do {
            try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in }) { try camera.exchange($0) }
            XCTFail("Expected collateral change failure")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Final bank comparison failed")) }
        XCTAssertEqual(camera.selector,2)
    }

    func testReadbackErrorStopsWritesAndReportsSelectorRecoveryAccurately() async throws {
        for refuseRestoration in [false, true] {
            let camera = SimulatedCamera()
            let baseline = camera.snapshots
            let preview = try CameraUploadPlanner.prepare(recipe: recipe(["sharpness": .number(2)]), target: 4, baseline: baseline)
            var saved = false
            var injected = false
            do {
                try await CameraBankWriter.upload(preview, identity: identity, saveBaseline: { banks in
                    XCTAssertEqual(banks, baseline); saved = true
                }) { command in
                    if case .write = command { XCTAssertTrue(saved) }
                    if !injected, !camera.recipeWrites.isEmpty, command == .bank(.read(.name)) {
                        injected = true
                        if refuseRestoration { camera.ignoreTargetSelect = 2 }
                        throw CameraImportError.invalid("Synthetic property read failure")
                    }
                    return try camera.exchange(command)
                }
                XCTFail("Expected readback failure")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("Synthetic property read failure"))
                XCTAssertTrue(error.localizedDescription.contains(refuseRestoration ? "restoration UNCONFIRMED" : "original selector restored"))
            }
            XCTAssertTrue(injected)
            XCTAssertEqual(camera.recipeWrites.count, 1)
            XCTAssertEqual(camera.recipeWrites.first?.0, 4)
            XCTAssertEqual(camera.selector, refuseRestoration ? 4 : 2)
            XCTAssertEqual(camera.banks[4]?[.sharpness], baseline[3].values[.sharpness])
            for slot: UInt16 in 1...3 { XCTAssertEqual(camera.banks[slot], baseline[Int(slot - 1)].values) }
        }
    }

    func testDisconnectBeforeImmediateReadbackSendsNoFurtherCommands() async throws {
        let camera = SimulatedCamera()
        let baseline = camera.snapshots
        let preview = try CameraUploadPlanner.prepare(recipe: recipe(["clarity": .number(-1)]), target: 4, baseline: baseline)
        var saved = false
        do {
            try await CameraBankWriter.upload(preview, identity: identity, saveBaseline: { banks in
                XCTAssertEqual(banks, baseline); saved = true
            }) { command in
                if case .write = command { XCTAssertTrue(saved) }
                let result = try camera.exchange(command)
                if case .write = command { camera.usable = false }
                return result
            }
            XCTFail("Expected unconfirmed selector restoration")
        } catch { XCTAssertTrue(error.localizedDescription.contains("restoration UNCONFIRMED")) }
        XCTAssertEqual(camera.recipeWrites.count, 1)
        XCTAssertEqual(camera.rejectedAfterInvalidation, 2)
        XCTAssertEqual(camera.submitted.last, .write(camera.recipeWrites[0].1))
        XCTAssertEqual(camera.selector, 4)
        XCTAssertEqual(camera.banks[4]?[.clarity], baseline[3].values[.clarity])
        for slot: UInt16 in 1...3 { XCTAssertEqual(camera.banks[slot], baseline[Int(slot - 1)].values) }
    }

    func testInvalidatedTransportCannotRetryOrRestoreAfterTimedOutWrite() async throws {
        let camera = SimulatedCamera(); camera.timeoutProperty = .name
        let preview = try CameraUploadPlanner.prepare(recipe:recipe(["sharpness":.number(2)]),target:3,baseline:camera.snapshots)
        do {
            try await CameraBankWriter.upload(preview,identity:identity,saveBaseline:{ _ in }) { try camera.exchange($0) }
            XCTFail("Expected unconfirmed restoration")
        } catch { XCTAssertTrue(error.localizedDescription.contains("restoration UNCONFIRMED")) }
        XCTAssertEqual(camera.recipeWrites.count,1)
        XCTAssertEqual(camera.rejectedAfterInvalidation,1)
        XCTAssertEqual(camera.submitted.last,.write(camera.recipeWrites[0].1))
    }

    func testMobileUploadBaselineRejectsIncompleteOrInconsistentBank() throws {
        let camera = SimulatedCamera()
        let banks = camera.snapshots
        let connection = UUID()
        XCTAssertThrowsError(try MobileUploadBaseline(identity: identity, banks: Array(banks.dropLast()), connection: connection))
        var changed = banks
        var values = changed[0].values
        values.removeValue(forKey: .clarity)
        changed[0] = CameraBankSnapshot(bank: 1, values: values, unsupported: [])
        XCTAssertThrowsError(try MobileUploadBaseline(identity: identity, banks: changed, connection: connection))
        changed[0] = CameraBankSnapshot(bank: 1, values: banks[0].values, unsupported: [FujifilmBankProperty.clarity.rawValue])
        XCTAssertThrowsError(try MobileUploadBaseline(identity: identity, banks: changed, connection: connection))
        let other = CameraIdentity(manufacturer: "UNKNOWN", model: "X-M5", firmware: "1.30", advertisedPropertyCount: 61)
        XCTAssertThrowsError(try MobileUploadBaseline(identity: other, banks: banks, connection: connection))
    }

    @MainActor func testMobileUploadRejectsWrongConfirmationAndCameraWithoutCommands() async throws {
        let camera = SimulatedCamera()
        let connection = UUID()
        let baseline = try MobileUploadBaseline(identity: identity, banks: camera.snapshots, connection: connection)
        let draft = try baseline.prepare(recipe: recipe(["clarity": .number(-1)]), target: 4)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = RecipeBackupStore(root: root)
        let operation = MobileUploadExecution(draft: draft)
        for (id, slot, official, still, device) in [
            (UUID(), UInt16(4), true, true, connection),
            (draft.id, UInt16(3), true, true, connection),
            (draft.id, UInt16(4), false, true, connection),
            (draft.id, UInt16(4), true, false, connection),
            (draft.id, UInt16(4), true, true, UUID())
        ] {
            do {
                try await operation.execute(confirmedID: id, target: slot, officialBackup: official, jpegStillSlot: still,
                    connection: device, identity: identity, backups: store) { try camera.exchange($0) }
                XCTFail("Invalid approval must fail")
            } catch { XCTAssertTrue(camera.submitted.isEmpty) }
        }
        XCTAssertFalse(operation.attempted)
        XCTAssertNil(operation.snapshotURL)
    }

    @MainActor func testMobileUploadCreatesSnapshotAndVerifiesOnlySelectedSlot() async throws {
        let camera = SimulatedCamera()
        let connection = UUID()
        let original = camera.snapshots
        let baseline = try MobileUploadBaseline(identity: identity, banks: original, connection: connection)
        let draft = try baseline.prepare(recipe: recipe(["clarity": .number(-1)]), target: 4)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RecipeBackupStore(root: root)
        let operation = MobileUploadExecution(draft: draft)
        try await operation.execute(confirmedID: draft.id, target: 4, officialBackup: true, jpegStillSlot: true,
            connection: connection, identity: identity, backups: store) { command in
            if case .write = command {
                let path = try XCTUnwrap(operation.snapshotURL)
                let saved = try RecipeBackupStore.read(path)
                XCTAssertEqual(saved.recipes.map(\.name), ["Old C1","Old C2","Old C3","Old C4"])
            }
            return try camera.exchange(command)
        }
        XCTAssertEqual(camera.recipeWrites.map(\.0), [4,4])
        XCTAssertEqual(camera.selector, 2)
        XCTAssertEqual(camera.banks[4]?[.clarity], SimulatedCamera.word(UInt16(bitPattern: -10)))
        XCTAssertEqual(Array(camera.snapshots.prefix(3)), Array(original.prefix(3)))
        XCTAssertEqual(try store.entries().map(\.kind), [.beforeUpload])
        let count = camera.submitted.count
        do {
            try await operation.execute(confirmedID: draft.id, target: 4, officialBackup: true, jpegStillSlot: true,
                connection: connection, identity: identity, backups: store) { try camera.exchange($0) }
            XCTFail("A consumed preview cannot execute again")
        } catch { XCTAssertEqual(camera.submitted.count, count) }
    }

    @MainActor func testMobileUploadRejectsBaselineDriftAndSnapshotFailure() async throws {
        for drift in [true, false] {
            let camera = SimulatedCamera()
            let connection = UUID()
            let baseline = try MobileUploadBaseline(identity: identity, banks: camera.snapshots, connection: connection)
            let draft = try baseline.prepare(recipe: recipe(), target: 4)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            if drift { camera.banks[1]![.clarity] = SimulatedCamera.word(10) }
            else { try Data([1]).write(to: root) } // Not a directory: snapshot must fail.
            let operation = MobileUploadExecution(draft: draft)
            do {
                try await operation.execute(confirmedID: draft.id, target: 4, officialBackup: true, jpegStillSlot: true,
                    connection: connection, identity: identity, backups: RecipeBackupStore(root: root)) { try camera.exchange($0) }
                XCTFail("Unverified baseline or snapshot must stop upload")
            } catch {
                XCTAssertTrue(camera.recipeWrites.isEmpty)
                XCTAssertEqual(camera.selector, 2)
                XCTAssertNil(operation.snapshotURL)
            }
        }
    }

    @MainActor func testMobileUploadCancellationStopsSubsequentRecipeWritesAndRestoresSelector() async throws {
        let camera = SimulatedCamera()
        let connection = UUID()
        let baseline = try MobileUploadBaseline(identity: identity, banks: camera.snapshots, connection: connection)
        let draft = try baseline.prepare(recipe: recipe(["clarity": .number(-1)]), target: 4)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let operation = MobileUploadExecution(draft: draft)
        var cancelled = false
        do {
            try await operation.execute(confirmedID: draft.id, target: 4, officialBackup: true, jpegStillSlot: true,
                connection: connection, identity: identity, backups: RecipeBackupStore(root: root),
                isCancelled: { cancelled }) { command in
                let result = try camera.exchange(command)
                if case .write = command { cancelled = true }
                return result
            }
            XCTFail("Cancelled upload must not report success")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("original selector restored"))
            XCTAssertEqual(camera.recipeWrites.count, 1)
            XCTAssertEqual(camera.selector, 2)
            XCTAssertNotNil(operation.snapshotURL)
        }
    }

}

private final class SimulatedCamera {
    static func word(_ n: UInt16) -> Data { Data([UInt8(n & 255),UInt8(n >> 8)]) }
    static func name(_ s: String) -> Data {
        Data([UInt8(s.utf16.count + 1)] + s.utf16.flatMap { [UInt8($0 & 255),UInt8($0 >> 8)] } + [0,0])
    }
    var selector: UInt16 = 2
    var banks: [UInt16:[FujifilmBankProperty:Data]] = [:]
    var recipeWrites: [(UInt16,CameraPropertyWrite)] = []
    var failProperty: FujifilmBankProperty?
    var ignoreProperty: FujifilmBankProperty?
    var timeoutProperty: FujifilmBankProperty?
    var ignoreTargetSelect: UInt16?
    var mutateOtherBank = false
    var usable = true
    var rejectedAfterInvalidation = 0
    var submitted: [CameraTransferCommand] = []
    init() {
        for slot: UInt16 in 1...4 {
            var values = Dictionary(uniqueKeysWithValues:FujifilmBankProperty.allCases.filter { $0 != .selector }.map { ($0,Self.word(0)) })
            values[.name] = Self.name("Old C\(slot)")
            values[.filmSimulation] = Self.word(11)
            values[.whiteBalance] = Self.word(2)
            values[.kelvin] = Self.word(5000)
            values[.dynamicRange] = Self.word(100)
            values[.grain] = Self.word(2)
            banks[slot] = values
        }
    }
    var snapshots: [CameraBankSnapshot] { (UInt16(1)...4).map { CameraBankSnapshot(bank:$0,values:banks[$0]!,unsupported:[]) } }
    func exchange(_ command: CameraTransferCommand) throws -> Data {
        guard usable else { rejectedAfterInvalidation += 1; throw CameraImportError.invalid("Transport invalidated; no command sent") }
        submitted.append(command)
        switch command {
        case .bank(.identity): XCTFail("Unexpected identity request inside core writer"); return Data()
        case .bank(.select(let slot)):
            if slot != ignoreTargetSelect { selector = slot }
            return Data()
        case .bank(.read(.selector)): return Self.word(selector)
        case .bank(.read(let property)): return banks[selector]![property]!
        case .write(let write):
            recipeWrites.append((selector,write))
            if write.property == timeoutProperty { usable = false; throw CameraImportError.invalid("Timeout") }
            if write.property == failProperty { throw CameraImportError.response(0x201C) }
            if write.property == ignoreProperty { return Data() }
            var value = write.data
            if write.property == .grain, value == Self.word(1) {
                let old = banks[selector]![.grain]!
                value = Self.word([Self.word(4),Self.word(5),Self.word(7)].contains(old) ? 7 : 6)
            }
            banks[selector]![write.property] = value
            if mutateOtherBank { banks[4]![.smoothSkin] = Self.word(3) }
            return Data()
        }
    }
}
