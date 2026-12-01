import Foundation

/// JSON values are retained even when a newer producer adds fields this app cannot edit.
public enum JSONValue: Codable, Equatable {
    case string(String), number(Decimal), bool(Bool), object([String: JSONValue]), array([JSONValue]), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Decimal.self) { self = .number(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { self = .array(try c.decode([JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        }
    }
    public var string: String? { if case .string(let v) = self { return v }; return nil }
    public var object: [String: JSONValue]? { if case .object(let v) = self { return v }; return nil }
    public var array: [JSONValue]? { if case .array(let v) = self { return v }; return nil }
}

public enum LibraryError: LocalizedError {
    case invalid(String), newerVersion, conflict, tooLarge, metadataConflict(String), recipeConflict(String), cancelled
    public var errorDescription: String? {
        switch self {
        case .invalid(let reason): return "Invalid recipe document: \(reason)"
        case .newerVersion: return "This document uses a newer schema. It has not been changed."
        case .conflict: return "The library changed on disk. Reload it before saving; your draft has not been saved."
        case .tooLarge: return "Recipe documents must be 5 MB or smaller."
        case .metadataConflict(let key): return "Import contains conflicting library metadata (\(key)). Nothing was imported."
        case .recipeConflict(let name): return "A recipe named \"\(name)\" already exists. Edit that recipe or choose a different name."
        case .cancelled: return "Import cancelled. The library has not changed."
        }
    }
}

public struct Recipe: Identifiable, Equatable {
    public private(set) var fields: [String: JSONValue]
    public var id: UUID { UUID(uuidString: fields["id"]!.string!)! }
    public var name: String {
        get { fields["name"]?.string ?? "" }
        set { fields["name"] = .string(newValue) }
    }
    public var parameters: [String: JSONValue] {
        get { fields["parameters"]?.object ?? [:] }
        set { fields["parameters"] = .object(newValue) }
    }
    /// Name identity is independent of locale, case and surrounding whitespace.
    public var nameKey: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Ignore volatile camera provenance, but retain unknown fields and raw camera
    /// settings when deciding whether two records can safely share one library entry.
    public func hasSameContent(as other: Recipe) -> Bool {
        func content(_ recipe: Recipe) -> [String: JSONValue] {
            var fields = recipe.fields
            fields.removeValue(forKey: "id"); fields.removeValue(forKey: "name")
            if var camera = fields["cameraImport"]?.object {
                for key in ["importedAt", "bank", "selectorRestored"] { camera.removeValue(forKey: key) }
                fields["cameraImport"] = .object(camera)
                if let bank = recipe.fields["cameraImport"]?.object?["bank"] {
                    let generated = "Imported from X-M5 C\(bank.displayText). Compare these provisional display values with the camera menus. Raw values are retained in the JSON export. This is not a full settings backup."
                    if fields["notes"] == .string(generated) { fields.removeValue(forKey: "notes") }
                }
            }
            return fields
        }
        return nameKey == other.nameKey && content(self) == content(other)
    }
    public init(name: String = "Untitled recipe") {
        fields = ["id": .string(UUID().uuidString), "name": .string(name), "parameters": .object([:])]
    }
    public init(fields: [String: JSONValue]) throws {
        guard let id = fields["id"]?.string, UUID(uuidString: id) != nil,
              let name = fields["name"]?.string, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              fields["parameters"]?.object != nil else {
            throw LibraryError.invalid("each recipe needs a UUID, a name, and a parameters object")
        }
        self.fields = fields
    }
    public func duplicated() -> Recipe {
        var copy = self
        copy.fields["id"] = .string(UUID().uuidString)
        copy.name += " copy"
        return copy
    }
    public subscript(text key: String) -> String {
        get { fields[key]?.string ?? "" }
        set { fields[key] = .string(newValue) }
    }
}

public enum RecipeConflictResolution { case keepExisting, useIncoming, cancel }

public struct RecipeDocument: Equatable {
    public static let maximumBytes = 5 * 1024 * 1024
    public var metadata: [String: JSONValue]
    public var recipes: [Recipe]
    public init() { metadata = [:]; recipes = [] }

    public init(data: Data) throws {
        guard data.count <= Self.maximumBytes else { throw LibraryError.tooLarge }
        guard var root = try JSONDecoder().decode(JSONValue.self, from: data).object,
              case .number(let version) = root["schemaVersion"] else {
            throw LibraryError.invalid("missing schemaVersion")
        }
        guard version == 0 || version == 1 else {
            if version > 1 { throw LibraryError.newerVersion }
            throw LibraryError.invalid("unsupported schemaVersion")
        }
        guard let records = root.removeValue(forKey: "recipes")?.array else {
            throw LibraryError.invalid("missing recipes array")
        }
        root.removeValue(forKey: "schemaVersion")
        metadata = root
        recipes = try records.map { value in
            guard var fields = value.object else { throw LibraryError.invalid("recipe must be an object") }
            // Explicit v0 migration: parameter values used to be named settings.
            if version == 0 {
                guard fields["parameters"] == nil, let settings = fields.removeValue(forKey: "settings")?.object else {
                    throw LibraryError.invalid("v0 needs settings and cannot also contain parameters")
                }
                fields["parameters"] = .object(settings)
            }
            return try Recipe(fields: fields)
        }
        try validate()
    }

    /// Recipes matching a name or author search, ordered by name for display.
    public func recipes(matching query: String) -> [Recipe] {
        recipes
            .filter { recipe in
                query.isEmpty
                    || recipe.name.localizedCaseInsensitiveContains(query)
                    || recipe[text: "author"].localizedCaseInsensitiveContains(query)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func validate() throws {
        guard metadata["recipes"] == nil, metadata["schemaVersion"] == nil else {
            throw LibraryError.invalid("reserved metadata key")
        }
        var ids = Set<UUID>()
        for record in recipes {
            let validated = try Recipe(fields: record.fields)
            guard ids.insert(validated.id).inserted else { throw LibraryError.invalid("duplicate recipe UUID") }
        }
    }

    public func encoded() throws -> Data {
        try validate()
        var root = metadata
        root["schemaVersion"] = .number(1)
        root["recipes"] = .array(recipes.map { .object($0.fields) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(JSONValue.object(root))
        guard data.count <= Self.maximumBytes else { throw LibraryError.tooLarge }
        return data
    }

    public var hasDuplicateNames: Bool { Set(recipes.map(\.nameKey)).count != recipes.count }

    /// Manual edits cannot introduce a second entry with the same name.
    public func saving(_ recipe: Recipe) throws -> RecipeDocument {
        guard !recipes.contains(where: { $0.id != recipe.id && $0.nameKey == recipe.nameKey }) else {
            throw LibraryError.recipeConflict(recipe.name)
        }
        var result = self
        if let index = result.recipes.firstIndex(where: { $0.id == recipe.id }) { result.recipes[index] = recipe }
        else { result.recipes.append(recipe) }
        try result.validate()
        return result
    }

    public func duplicating(_ recipe: Recipe) -> Recipe {
        var copy = recipe.duplicated()
        let base = copy.name
        var suffix = 2
        while recipes.contains(where: { $0.nameKey == copy.nameKey }) {
            copy.name = "\(base) \(suffix)"; suffix += 1
        }
        return copy
    }

    /// Read older libraries without deleting records; consolidate only when requested.
    public func resolvingDuplicateNames(resolve: (Recipe, Recipe) throws -> RecipeConflictResolution) throws -> RecipeDocument {
        var empty = RecipeDocument(); empty.metadata = metadata
        return try empty.merging(self, resolve: resolve)
    }

    /// Compute a complete candidate before any disk write. Repeated imports are
    /// idempotent; differing records require an explicit choice, never last-write-wins.
    public func merging(_ incoming: RecipeDocument,
                        resolve: (Recipe, Recipe) throws -> RecipeConflictResolution = { existing, _ in
                            throw LibraryError.recipeConflict(existing.name)
                        }) throws -> RecipeDocument {
        try validate(); try incoming.validate()
        var result = self
        for (key, value) in incoming.metadata {
            if let old = result.metadata[key], old != value { throw LibraryError.metadataConflict(key) }
            result.metadata[key] = value
        }
        guard !hasDuplicateNames else { throw LibraryError.invalid("resolve existing duplicate names before importing") }
        for recipe in incoming.recipes {
            let idIndex = result.recipes.firstIndex(where: { $0.id == recipe.id })
            let nameIndex = result.recipes.firstIndex(where: { $0.nameKey == recipe.nameKey })
            if let idIndex, let nameIndex, idIndex != nameIndex {
                throw LibraryError.invalid("incoming ID and name match different library recipes; rename or correct the incoming recipe first")
            }
            guard let index = idIndex ?? nameIndex else { result.recipes.append(recipe); continue }
            let existing = result.recipes[index]
            if existing.hasSameContent(as: recipe) { continue }
            switch try resolve(existing, recipe) {
            case .keepExisting: break
            case .useIncoming:
                var fields = recipe.fields
                fields["id"] = .string(existing.id.uuidString)
                result.recipes[index] = try Recipe(fields: fields)
            case .cancel: throw LibraryError.cancelled
            }
        }
        try result.validate()
        return result
    }
}
