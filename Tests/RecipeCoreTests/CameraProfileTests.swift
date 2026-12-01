import XCTest
@testable import RecipeCore

final class CameraProfileTests: XCTestCase {
    func testOnlyVerifiedModelFirmwareHasATransferProfile() throws {
        for name in ["X-M5", "FUJIFILM X-M5"] {
            let identity = CameraIdentity(manufacturer: "FUJIFILM", model: name, firmware: "1.30", advertisedPropertyCount: 61)
            let profile = try CameraProfile.requireTransferSupport(identity)
            XCTAssertEqual(profile.slots, 1...4)
        }
        for name in CameraModel.processor5.map(\.name) + ["Unknown", "X-M50"] {
            guard name != "X-M5" else { continue }
            XCTAssertThrowsError(try CameraProfile.requireTransferSupport(.init(manufacturer: "FUJIFILM", model: name, firmware: "1.30", advertisedPropertyCount: 61)))
        }
        XCTAssertThrowsError(try CameraProfile.requireTransferSupport(.init(manufacturer: "FUJIFILM", model: "X-M5", firmware: "1.31", advertisedPropertyCount: 61)))
    }

    func testUnsupportedModelsCannotReachSelectorCommands() async {
        for model in ["X-T5", "GFX100 II", "Unknown"] {
            do {
                _ = try await CameraBankReader.read(identity: .init(manufacturer: "FUJIFILM", model: model, firmware: "1.30", advertisedPropertyCount: 61)) { _ in
                    XCTFail("Unsupported profile must fail before any property command"); return Data()
                }
                XCTFail("Expected profile refusal")
            } catch {}
        }
    }
}
