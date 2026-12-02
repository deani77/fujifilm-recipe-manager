import Foundation

/// A transfer profile is evidence about one model/firmware, not its processor family.
public struct CameraProfile {
    public let model: String
    public let firmware: String
    public let slots: ClosedRange<UInt16>
    public static let xm5 = CameraProfile(model: "X-M5", firmware: XM5ProtocolReference.reportedFirmware,
                                         slots: XM5ProtocolReference.customBanks)

    public static func requireTransferSupport(_ identity: CameraIdentity) throws -> CameraProfile {
        let model = identity.model.hasPrefix("FUJIFILM ") ? String(identity.model.dropFirst(9)) : identity.model
        guard model == xm5.model, identity.firmware == xm5.firmware else {
            let family = CameraModel.processor5.contains { $0.name == model }
                ? "Sharing X-Processor 5 does not verify slot layouts or USB recipe commands. " : ""
            throw CameraImportError.invalid("\(identity.model) firmware \(identity.firmware) is not enabled for recipe transfer. \(family)Enabled profile: X-M5 firmware 1.30. No selector changed.")
        }
        return xm5
    }
}

/// Manufacturer-confirmed processor family, reviewed 1 December 2026.
/// Entries identify development targets only; see docs/CAMERA_COMPATIBILITY.md.
public struct CameraModel: Identifiable {
    public var id: String { name }
    public let name: String
    public let specificationURL: URL
    private init(_ name: String, _ slug: String) {
        self.name = name
        specificationURL = URL(string: "https://www.fujifilm-x.com/global/products/cameras/\(slug)/specifications/")!
    }
    public static let processor5: [CameraModel] = [
        .init("X-M5", "x-m5"), .init("X-H2S", "x-h2s"), .init("X-H2", "x-h2"),
        .init("X-T5", "x-t5"), .init("X-S20", "x-s20"), .init("X-T50", "x-t50"),
        .init("X100VI", "x100vi"), .init("X-E5", "x-e5"), .init("X-T30 III", "x-t30-iii"),
        .init("GFX100 II", "gfx100-ii"), .init("GFX100S II", "gfx100s-ii"),
        .init("GFX100RF", "gfx100rf"), .init("GFX ETERNA 55", "gfx-eterna-55")
    ]
}
