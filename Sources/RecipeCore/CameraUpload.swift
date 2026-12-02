import Foundation

/// Only the planner can construct recipe writes; raw import metadata is never replayed.
public struct CameraPropertyWrite: Equatable {
    public let property: FujifilmBankProperty
    public let data: Data
    fileprivate init(_ property: FujifilmBankProperty, _ data: Data) {
        self.property = property; self.data = data
    }
}

public enum CameraTransferCommand: Equatable {
    case bank(BankImportCommand)
    case write(CameraPropertyWrite)

    public func encoded(transaction: UInt32) throws -> (command: Data, outData: Data?) {
        switch self {
        case .bank(let command): return try command.encoded(transaction: transaction)
        case .write(let write):
            let t = transaction
            return (Data([16,0,0,0,1,0,0x16,0x10,
                          UInt8(t & 255),UInt8((t >> 8) & 255),UInt8((t >> 16) & 255),UInt8(t >> 24),
                          UInt8(write.property.rawValue & 255),UInt8(write.property.rawValue >> 8),0,0]), write.data)
        }
    }
    public func payload(data: Data, response: Data, transaction: UInt32) throws -> Data {
        switch self {
        case .bank(let command): return try command.payload(data: data, response: response, transaction: transaction)
        case .write: return try CameraPTPReply.payload(data: data, response: response, transaction: transaction, operation: 0x1016)
        }
    }
}

public struct CameraUploadChange: Identifiable {
    public var id: UInt16 { property.rawValue }
    public let property: FujifilmBankProperty
    public let label: String
    public let before: String
    public let after: String
}

public struct CameraUploadPreview {
    public let target: UInt16
    public let incomingName: String
    public let existingName: String
    public let changes: [CameraUploadChange]
    public let baseline: [CameraBankSnapshot]
    fileprivate let writes: [CameraPropertyWrite]
    fileprivate let expected: [FujifilmBankProperty: Data]
}

public enum CameraUploadPlanner {
    /// Camera-independent checks for the editor. Destination-dependent validation
    /// still runs against the actual bank immediately before preview and upload.
    public static func editingIssues(_ recipe: Recipe) -> [String] {
        var issues: [String] = []
        do { try validateRecipe(recipe) } catch { issues.append(error.localizedDescription) }
        let values = recipe.parameters.mapValues(\.displayText)
        let inactive = RecipeParameter.inactiveUploadKeys(values: values)
        if !inactive.isEmpty {
            let labels = inactive.map { key in RecipeParameter.all.first { $0.id == key }!.label }
            issues.append("Inactive settings are still specified: \(labels.joined(separator: ", ")). Clear them before uploading.")
        }
        if values["whiteBalance"] != nil || values["colorTemperature"] != nil {
            if values["wbShiftRed"] == nil || values["wbShiftBlue"] == nil {
                issues.append("Choose both white-balance shifts, including zero, when specifying white balance or Kelvin.")
            }
        }
        if values["colorTemperature"] != nil && values["whiteBalance"] != "Color temperature" {
            issues.append("Choose Color temperature white balance for a Kelvin value.")
        }
        if ["dynamicRange", "highlight", "shadow"].contains(where: { values[$0] != nil }), values["dynamicRangePriority"] == nil {
            issues.append("Choose D range priority Off when specifying dynamic range or tone curves.")
        }
        if values["grainStrength"] != nil && values["grainStrength"] != "Off" && values["grainSize"] == nil {
            issues.append("Choose a grain size when specifying grain strength.")
        }
        return issues
    }

    static func word(_ n: UInt16) -> Data { Data([UInt8(n & 255), UInt8(n >> 8)]) }
    static func number(_ data: Data?, _ property: FujifilmBankProperty) throws -> UInt16 {
        guard let data, case .word(let value) = try FujifilmPropertyValue.decode(data, for: property) else {
            throw CameraImportError.invalid("Missing required camera property")
        }
        return value
    }
    public static func validateRecipe(_ recipe: Recipe) throws {
        let units = Array(recipe.name.utf16)
        guard !recipe.name.trimmingCharacters(in: .whitespaces).isEmpty, units.count <= 25,
              units.allSatisfy({ (0x20...0x7E).contains($0) }) else {
            throw CameraImportError.invalid("Camera names must contain 1–25 printable ASCII characters. Edit the recipe name first.")
        }
        for (key, value) in recipe.parameters {
            guard let spec = RecipeParameter.all.first(where: { $0.id == key }) else {
                throw CameraImportError.invalid("Unsupported recipe setting: \(key). No camera settings were written.")
            }
            if key == "exposureNotes" { continue }
            guard value.isEditableScalar, let parsed = try spec.parse(value.displayText),
                  spec.bounds != nil || spec.choices.contains(parsed.displayText) else {
                throw CameraImportError.invalid("Unsupported value for \(spec.label). Edit it before uploading.")
            }
        }
    }

    /// Conservative first profile: refuse state conflicts instead of silently changing dependencies.
    public static func prepare(recipe: Recipe, target: UInt16, baseline: [CameraBankSnapshot]) throws -> CameraUploadPreview {
        try validateRecipe(recipe)
        guard XM5ProtocolReference.customBanks.contains(target), baseline.map(\.bank) == [1,2,3,4],
              let bank = baseline.first(where: { $0.bank == target }),
              let nameData = bank.values[.name], case .name(let oldName) = try FujifilmPropertyValue.decode(nameData, for: .name) else {
            throw CameraImportError.invalid("A complete C1–C4 snapshot and a destination in C1–C4 are required")
        }
        var desired: [FujifilmBankProperty: Data] = [:]
        var labels: [FujifilmBankProperty: (String, String)] = [:]
        func set(_ property: FujifilmBankProperty, _ code: UInt16, _ key: String) {
            desired[property] = word(code)
            labels[property] = (RecipeParameter.all.first { $0.id == key }!.label, recipe.parameters[key]!.displayText)
        }
        let nameUnits = Array(recipe.name.utf16)
        var encodedName = Data([UInt8(nameUnits.count + 1)])
        for n in nameUnits { encodedName.append(contentsOf: [UInt8(n),0]) }
        encodedName.append(contentsOf: [0,0])
        if oldName != recipe.name { desired[.name] = encodedName; labels[.name] = ("Name", recipe.name) }
        for setting in RecipeParameter.cameraEnums {
            if let value = recipe.parameters[setting.key],
               let choice = setting.values.first(where: { $0.name == value.displayText }) {
                set(setting.property, choice.code, setting.key)
            }
        }
        for (key, property, scale) in [("highlight",FujifilmBankProperty.highlight,10),("shadow",.shadow,10),("color",.color,10),("sharpness",.sharpness,10),("clarity",.clarity,10),("wbShiftRed",.wbShiftRed,1),("wbShiftBlue",.wbShiftBlue,1),("colorTemperature",.kelvin,1)] {
            if let value = recipe.parameters[key], let decimal = Decimal(string: value.displayText, locale: Locale(identifier: "en_US_POSIX")) {
                set(property,UInt16(bitPattern: Int16(NSDecimalNumber(decimal: decimal * Decimal(scale)).intValue)),key)
            }
        }
        if let value = recipe.parameters["highISONoiseReduction"] {
            let table: [String: UInt16] = ["-4":0x8000,"-3":0x7000,"-2":0x4000,"-1":0x3000,"0":0x2000,"1":0x1000,"2":0,"3":0x6000,"4":0x5000]
            guard let code = table[value.displayText] else { throw CameraImportError.invalid("Invalid noise reduction") }
            set(.highISONoiseReduction,code,"highISONoiseReduction")
        }
        var grainPrefix: CameraPropertyWrite?
        if recipe.parameters["grainStrength"] != nil || recipe.parameters["grainSize"] != nil {
            let old = try number(bank.values[.grain], .grain)
            let strengths: [UInt16:String] = [1:"Off",2:"Weak",3:"Strong",4:"Weak",5:"Strong",6:"Off",7:"Off"]
            let sizes: [UInt16:String] = [2:"Small",3:"Small",4:"Large",5:"Large",6:"Small",7:"Large"]
            guard let strength = recipe.parameters["grainStrength"]?.string ?? strengths[old],
                  let size = recipe.parameters["grainSize"]?.string ?? sizes[old] else {
                throw CameraImportError.invalid("Specify both grain strength and size before uploading to this slot")
            }
            let code: UInt16 = strength == "Off" ? (size == "Small" ? 6 : 7) : (size == "Small" ? (strength == "Weak" ? 2 : 3) : (strength == "Weak" ? 4 : 5))
            if word(code) != bank.values[.grain] {
                desired[.grain] = word(code); labels[.grain] = ("Grain", "\(strength), \(size)")
                if strength == "Off" { grainPrefix = CameraPropertyWrite(.grain,word(size == "Small" ? 2 : 5)) }
            }
        }
        // Omitted fields remain unchanged. Reject unsupported properties even when the value matches.
        for property in desired.keys {
            guard bank.values[property] != nil else { throw CameraImportError.invalid("Destination does not support \(property). Nothing will be written.") }
        }
        let wbChanged = desired[.whiteBalance] != nil && desired[.whiteBalance] != bank.values[.whiteBalance]
        let kelvinChanged = desired[.kelvin] != nil && desired[.kelvin] != bank.values[.kelvin]
        if wbChanged || kelvinChanged {
            guard desired[.wbShiftRed] != nil, desired[.wbShiftBlue] != nil else {
                throw CameraImportError.invalid("Include both white-balance shifts when changing white balance or Kelvin")
            }
        }
        if desired[.kelvin] != nil {
            guard try number(desired[.whiteBalance] ?? bank.values[.whiteBalance], .whiteBalance) == 0x8007 else {
                throw CameraImportError.invalid("Color temperature requires Color temperature white balance")
            }
        }
        let priority = try number(desired[.dynamicRangePriority] ?? bank.values[.dynamicRangePriority], .dynamicRangePriority)
        if priority != 0 && [FujifilmBankProperty.dynamicRange,.highlight,.shadow].contains(where: { desired[$0] != nil && desired[$0] != bank.values[$0] }) {
            throw CameraImportError.invalid("Set D range priority to Off before changing dynamic range or tone curves")
        }
        let simulation = try number(desired[.filmSimulation] ?? bank.values[.filmSimulation], .filmSimulation)
        if RecipeParameter.monochromeCodes.contains(simulation), let color = desired[.color], color != bank.values[.color] {
            throw CameraImportError.invalid("Color cannot be changed with a monochrome film simulation. Leave Color unspecified.")
        }
        // Keep shifts in the plan after mode/Kelvin writes even if their old bytes match.
        let forced: Set<FujifilmBankProperty> = wbChanged || kelvinChanged ? [.wbShiftRed,.wbShiftBlue] : []
        desired = desired.filter { forced.contains($0.key) || $0.value != bank.values[$0.key] }
        var order: [FujifilmBankProperty] = [.name]
        if priority == 0 { order.append(.dynamicRangePriority) }
        order += [.filmSimulation,.grain,.colorChrome,.colorChromeBlue,.whiteBalance,.kelvin,.wbShiftRed,.wbShiftBlue,.dynamicRange,.highlight,.shadow,.color,.sharpness,.highISONoiseReduction,.clarity]
        if priority != 0 { order.append(.dynamicRangePriority) }
        var writes: [CameraPropertyWrite] = []
        var changes: [CameraUploadChange] = []
        let display = try CameraRecipeDocument.make(identity: CameraIdentity(manufacturer: "FUJIFILM",model:"X-M5",firmware:"1.30",advertisedPropertyCount:0), banks:[bank]).recipes[0]
        for property in order {
            guard let data = desired[property], let label = labels[property] else { continue }
            if property == .grain, let prefix = grainPrefix { writes.append(prefix) }
            writes.append(CameraPropertyWrite(property, property == .grain && grainPrefix != nil ? word(1) : data))
            let key = RecipeParameter.all.first { $0.label == label.0 }?.id
            let before = property == .name ? oldName : (property == .grain ? "\(display.parameters["grainStrength"]?.displayText ?? "Unknown"), \(display.parameters["grainSize"]?.displayText ?? "Unknown")" : key.flatMap { display.parameters[$0]?.displayText } ?? "Raw \(bank.values[property]!.map { String(format:"%02X",$0) }.joined())")
            changes.append(CameraUploadChange(property:property,label:label.0,before:before,after:label.1))
        }
        return CameraUploadPreview(target:target,incomingName:recipe.name,existingName:oldName,changes:changes,baseline:baseline,writes:writes,expected:desired)
    }
}

public enum CameraBankWriter {
    /// Revalidate the preview and save a local snapshot before the first recipe write.
    /// No automatic rollback: a failed write may already have changed the destination.
    public static func upload(_ preview: CameraUploadPreview, identity: CameraIdentity,
                              saveBaseline: ([CameraBankSnapshot]) throws -> Void,
                              exchange: (CameraTransferCommand) async throws -> Data) async throws {
        let current = try await CameraBankReader.read(identity: identity) { try await exchange(.bank($0)) }
        guard current == preview.baseline else { throw CameraImportError.invalid("Camera settings changed since preview. Review a new preview; no recipe settings were written.") }
        guard !preview.writes.isEmpty else { return }
        try saveBaseline(current)
        let original = try CameraUploadPlanner.number(try await exchange(.bank(.read(.selector))), .selector)
        guard XM5ProtocolReference.customBanks.contains(original) else { throw CameraImportError.invalid("Invalid original selector") }
        var failure: Error?
        var attempted = false
        do {
            _ = try await exchange(.bank(.select(preview.target)))
            try await Task.sleep(nanoseconds:100_000_000)
            for write in preview.writes {
                guard try CameraUploadPlanner.number(try await exchange(.bank(.read(.selector))), .selector) == preview.target else { throw CameraImportError.invalid("Destination selector changed. Stopping.") }
                attempted = true
                _ = try await exchange(.write(write))
                let data = try await exchange(.bank(.read(write.property)))
                if write.property == .grain && write.data == CameraUploadPlanner.word(1) {
                    guard data == preview.expected[.grain] else { throw CameraImportError.invalid("Grain readback did not match strength and remembered size") }
                } else {
                    guard data == write.data else { throw CameraImportError.invalid("Written \(write.property) did not read back") }
                }
            }
            let after = try await CameraBankReader.read(identity:identity) { try await exchange(.bank($0)) }
            for (before, actual) in zip(current,after) {
                var expected = before.values
                if before.bank == preview.target { expected.merge(preview.expected) { _,new in new } }
                guard actual.bank == before.bank, actual.values == expected, actual.unsupported == before.unsupported else {
                    throw CameraImportError.invalid("Final bank comparison failed, including an unrelated or unwritten property")
                }
            }
        } catch { failure = error }
        do {
            _ = try await exchange(.bank(.select(original)))
            try await Task.sleep(nanoseconds:100_000_000)
            guard try CameraUploadPlanner.number(try await exchange(.bank(.read(.selector))), .selector) == original else { throw CameraImportError.invalid("Selector readback mismatch") }
        } catch {
            throw CameraImportError.invalid("Upload stopped. Original selector restoration UNCONFIRMED. \(attempted ? "The destination may be partially changed." : "No recipe write was attempted.") \(failure?.localizedDescription ?? "") \(error.localizedDescription)")
        }
        if let failure { throw CameraImportError.invalid("Upload stopped; original selector restored. \(attempted ? "The destination may be partially changed; do not retry blindly." : "No recipe write was attempted.") \(failure.localizedDescription)") }
    }
}
