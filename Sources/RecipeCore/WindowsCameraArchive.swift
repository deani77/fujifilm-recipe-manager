import Foundation

/// Adapter for the bounded Windows helper's verified four-bank snapshot.
public enum WindowsCameraArchive {
    private struct Archive: Decodable {
        let schema: String
        let camera: String
        let firmware: String
        let originalSelector: UInt16
        let selectorRestored: Bool
        let originalBankVerifiedUnchanged: Bool
        let banks: [Bank]
    }
    private struct Bank: Decodable {
        let selector: UInt16
        let name: String
        let rawWords: [String: UInt16]
    }
    public static func decode(_ data: Data) throws -> RecipeDocument {
        guard data.count <= 65536 else { throw LibraryError.tooLarge }
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        guard archive.schema == "fujifilm-four-bank-raw-v1", archive.camera == "X-M5",
              archive.firmware == XM5ProtocolReference.reportedFirmware,
              XM5ProtocolReference.customBanks.contains(archive.originalSelector),
              archive.selectorRestored, archive.originalBankVerifiedUnchanged,
              archive.banks.map(\.selector).sorted() == Array(XM5ProtocolReference.customBanks) else {
            throw LibraryError.invalid("Camera snapshot incomplete or original selector not verified")
        }
        let properties = FujifilmBankProperty.allCases.filter { $0 != .selector && $0 != .name }
        let keys = Set(properties.map { String($0.rawValue, radix: 16) })
        let banks = try archive.banks.sorted { $0.selector < $1.selector }.map { bank in
            let units = Array(bank.name.utf16)
            guard Set(bank.rawWords.keys) == keys, units.count <= 254,
                  units.allSatisfy({ $0 != 0 && !(0xd800...0xdfff).contains($0) }) else {
                throw LibraryError.invalid("Malformed bank snapshot")
            }
            var values: [FujifilmBankProperty: Data] = [:]
            var name = Data([UInt8(units.count + 1)])
            for u in units { name.append(UInt8(u & 255)); name.append(UInt8(u >> 8)) }
            name.append(contentsOf: [0,0])
            values[.name] = name
            for property in properties {
                guard let value = bank.rawWords[String(property.rawValue,radix:16)] else {
                    throw LibraryError.invalid("Missing raw word")
                }
                values[property] = Data([UInt8(value & 255), UInt8(value >> 8)])
            }
            return CameraBankSnapshot(bank: bank.selector, values: values, unsupported: [])
        }
        let identity = CameraIdentity(manufacturer: "FUJIFILM", model: archive.camera,
                                      firmware: archive.firmware, advertisedPropertyCount: 0)
        return try CameraRecipeDocument.make(identity: identity, banks: banks)
    }
}
