import Foundation

/// A conservative parser for recognized *written* recipes, not image metadata.
/// Only explicitly labelled, supported values are proposed. No camera I/O.
public struct RecipeTextRecognition: Equatable {
    public let values: [String: JSONValue]
    public let warnings: [String]
    public var draft: Recipe {
        var recipe = Recipe(name: "")
        recipe.parameters = values
        return recipe
    }

    private static let aliases: [(key: String, labels: [String])] = [
        ("filmSimulation", ["film simulation", "film sim", "simulation"]),
        ("grainCombined", ["grain effect", "grain"]),
        ("grainStrength", ["grain strength"]),
        ("grainSize", ["grain size"]),
        ("colorChromeBlue", ["color chrome fx blue", "colour chrome fx blue", "color chrome effect blue", "colour chrome effect blue", "color chrome blue", "colour chrome blue"]),
        ("colorChrome", ["color chrome effect", "colour chrome effect", "color chrome", "colour chrome"]),
        ("whiteBalance", ["white balance", "wb.", "wb"]),
        ("wbCombined", ["white balance shift", "wb shift", "wb fine tune"]),
        ("colorTemperature", ["color temperature", "colour temperature", "kelvin", "color temperature (k)"]),
        ("wbShiftRed", ["wb shift red", "red shift", "wb red"]),
        ("wbShiftBlue", ["wb shift blue", "blue shift", "wb blue"]),
        ("dynamicRangePriority", ["dynamic range priority", "d range priority", "d-range priority", "dr priority", "drp"]),
        ("dynamicRange", ["dynamic range", "dr"]),
        ("highlight", ["highlight tone", "highlights", "highlight"]),
        ("shadow", ["shadow tone", "shadows", "shadow"]),
        ("color", ["color", "colour", "saturation"]),
        ("sharpness", ["sharpness", "sharpening", "sharp"]),
        ("highISONoiseReduction", ["high iso noise reduction", "high iso nr", "noise reduction", "nr"]),
        ("clarity", ["clarity"]),
        ("exposureNotes", ["exposure compensation", "exposure guidance", "exposure comp"])
    ]
    private static let specs = Dictionary(uniqueKeysWithValues: RecipeParameter.all.map { ($0.id, $0) })

    public static func parse(_ text: String) -> RecipeTextRecognition {
        guard text.utf8.count <= 32_768 else {
            return .init(values: [:], warnings: ["Text is too long. Crop or shorten the recipe text."])
        }
        var values: [String: JSONValue] = [:]
        var conflicting = Set<String>()
        var warnings: [String] = []
        func reject(_ key: String, _ raw: String) {
            warnings.append("Check \(specs[key]?.label ?? key): \(raw.prefix(100))")
        }
        func put(_ key: String, _ raw: String) {
            guard !conflicting.contains(key) else { return }
            guard let spec = specs[key],
                  let normalized = normalizedValue(raw, for: spec),
                  let parsed = try? spec.parse(normalized) else {
                values.removeValue(forKey: key)
                conflicting.insert(key)
                reject(key, raw)
                return
            }
            if let old = values[key], old != parsed {
                values.removeValue(forKey: key)
                conflicting.insert(key)
                warnings.append("Conflicting \(spec.label) values. Choose manually.")
            } else {
                values[key] = parsed
            }
        }
        func shifts(_ raw: String, modeAllowed: Bool = false) -> String? {
            // Consume each labelled pair once, left to right. Reject any leftover
            // text except an explicit WB mode and separators; "+2 Red3" is ambiguous.
            let s = normalizedMinus(raw)
            let pattern = #"(?i)(?<![a-z0-9.])(?:(red|blue|r|b)\s*[:=]?\s*([+-]?[0-9]+)(?![0-9.a-z])|([+-]?[0-9]+)\s*(red|blue|r|b)(?![a-z0-9.]))"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            let matches = regex.matches(in: s, range: NSRange(s.startIndex..., in: s))
            guard let first = matches.first, let firstRange = Range(first.range, in: s) else { return nil }
            let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;/&()[]"))
            func clean(_ part: Substring) -> String {
                String(part).trimmingCharacters(in: separators)
            }
            func isSeparator(_ part: Substring) -> Bool {
                clean(part).isEmpty || clean(part).lowercased() == "and"
            }
            let prefix = clean(s[..<firstRange.lowerBound])
            if modeAllowed {
                guard !prefix.isEmpty,
                      Self.isWhiteMode(prefix) else { return nil }
            } else if !prefix.isEmpty {
                return nil
            }
            var previous = firstRange.lowerBound
            var pairs: [(String, String)] = []
            for match in matches {
                guard let range = Range(match.range, in: s),
                      isSeparator(s[previous..<range.lowerBound]) else { return nil }
                func group(_ index: Int) -> String? {
                    guard let r = Range(match.range(at: index), in: s) else { return nil }
                    return String(s[r])
                }
                guard let color = group(1) ?? group(4), let number = group(2) ?? group(3) else { return nil }
                pairs.append((color.lowercased().hasPrefix("r") ? "wbShiftRed" : "wbShiftBlue", number))
                previous = range.upperBound
            }
            guard isSeparator(s[previous...]) else { return nil }
            for (key, number) in pairs { put(key, number) }
            return prefix
        }

        func process(_ key: String, _ raw: String) {
            switch key {
            case "grainCombined":
                let parts = raw.lowercased().split(whereSeparator: { $0.isWhitespace || ",/;()-".contains($0) })
                var found = false
                for part in parts {
                    switch String(part) {
                    case "off", "weak", "strong": put("grainStrength", String(part)); found = true
                    case "large", "small": put("grainSize", String(part)); found = true
                    default: reject("grainStrength", String(part))
                    }
                }
                if !found { reject("grainStrength", raw) }
            case "wbCombined":
                if shifts(raw) == nil { reject("wbCombined", raw) }
            case "whiteBalance":
                let s = normalizedMinus(raw)
                if let mode = shifts(s, modeAllowed: true) {
                    whiteMode(mode, put: put)
                } else if shifts(s) != nil {
                    // A WB shift alone does not establish the white balance mode.
                    warnings.append("White balance mode not specified. Choose manually.")
                } else {
                    whiteMode(s, put: put)
                }
            default: put(key, raw)
            }
        }

        // Accept a colon, equals sign, a spaced dash, or labelled whitespace.
        // If OCR wraps the value onto the next line, do not consume a new label.
        var pending: String?
        for line in text.components(separatedBy: .newlines).flatMap(splitVisualFields) {
            var row = normalizedMinus(line).trimmingCharacters(in: .whitespacesAndNewlines)
            while let first = row.first, "•*▪◦".contains(first) {
                row.removeFirst(); row = row.trimmingCharacters(in: .whitespaces)
            }
            guard !row.isEmpty else { continue }
            if let (key, value) = labelled(row) {
                if let previous = pending { reject(previous, "missing value") }
                pending = nil
                if value.isEmpty { pending = key }
                else { process(key, value) }
            } else if let key = pending {
                pending = nil
                process(key, row)
            } else if let (key, value) = labelledShift(row) {
                process(key, value)
            }
        }
        if let pending { reject(pending, "missing value") }
        if values.isEmpty { warnings.append("No supported settings recognized. Edit the text or choose a clearer image.") }
        return .init(values: values, warnings: warnings)
    }

    /// Numeric image-quality controls used as independent column labels.
    /// Restrict the no-punctuation fallback to these fields, to avoid splitting
    /// values such as Classic Chrome or Color temperature (white balance).
    private static let independentNumericKeys: Set<String> = ["highlight", "shadow", "color", "sharpness", "highISONoiseReduction", "clarity"]

    /// Vision observations can be separate labels followed by separate values.
    /// A known numeric setting can mark a new group within one visual row.
    public static func startsIndependentNumericField(_ text: String) -> Bool {
        guard let (key, value) = labelled(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              independentNumericKeys.contains(key) else { return false }
        return value.isEmpty || firstRange(#"^[+-]?\s*[0-9]+(?:\.[0-9]+)?$"#, in: normalizedMinus(value)) != nil
    }

    /// A visual row can contain two independent label/value pairs, or a
    /// combined highlight/shadow line. Split explicit known labels, and
    /// unpunctuated numeric labels only with a numeric value or missing tail.
    private static func splitVisualFields(_ raw: String) -> [String] {
        let row = normalizedMinus(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        let unbulleted = row.drop(while: { $0.isWhitespace || "•*▪◦".contains($0) })
        guard labelled(String(unbulleted)) != nil else { return [raw] }
        func labelPattern(_ labels: [String]) -> String {
            labels.sorted { $0.count > $1.count }
                .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        }
        let explicit = labelPattern(aliases.flatMap(\.labels))
        let numeric = labelPattern(aliases.filter { independentNumericKeys.contains($0.key) }.flatMap(\.labels))
        // Prefer the full label (e.g. Color Chrome FX Blue), not a suffix.
        let pattern = "(?i)(?<![a-z0-9])(?:(?:" + explicit + ")\\s*[:=]|(?:" + numeric + #")(?=\s+[+-]?\s*[0-9]+(?:\.[0-9]+)?(?:\s|/|;|$)|\s*$))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [raw] }
        let matches = regex.matches(in: row, range: NSRange(row.startIndex..., in: row))
        var starts = [row.startIndex]
        for match in matches {
            guard let r = Range(match.range, in: row), r.lowerBound > row.startIndex else { continue }
            let prefix = row[..<r.lowerBound]
            // Ignore the first label's position after a bullet. Splitting a
            // second label needs a separator; no punctuation-free guesses.
            guard !prefix.allSatisfy({ $0.isWhitespace || "•*▪◦".contains($0) }),
                  let before = prefix.last, before.isWhitespace || "/;".contains(before) else { continue }
            starts.append(r.lowerBound)
        }
        guard starts.count > 1 else { return [raw] }
        let stops = Array(starts.dropFirst()) + [row.endIndex]
        return zip(starts, stops).enumerated().map { index, pair in
            var part = String(row[pair.0..<pair.1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if index < stops.count - 1 {
                while let last = part.last, "/;".contains(last) {
                    part.removeLast()
                    part = part.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            return part
        }
    }

    private static func labelled(_ row: String) -> (String, String)? {
        let candidates = aliases.flatMap { field in field.labels.map { (field.key, $0) } }
            .sorted { $0.1.count > $1.1.count }
        for (key, label) in candidates {
            let pattern = "(?i)^" + NSRegularExpression.escapedPattern(for: label) + "(?:\\s*(?::|=)\\s*|\\s+|$)"
            if let range = firstRange(pattern, in: row) {
                var value = String(row[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                // A spaced dash is a separator for categorical fields only.
                // For signed numeric fields it can be the actual minus sign.
                if specs[key]?.bounds == nil, key != "exposureNotes",
                   !row[range].contains(":"), !row[range].contains("="), value.hasPrefix("- ") {
                    value = String(value.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                return (key, value)
            }
        }
        return nil
    }

    private static func labelledShift(_ row: String) -> (String, String)? {
        for (key, label) in [("wbShiftRed", "red|r"), ("wbShiftBlue", "blue|b")] {
            let hits = captures("(?i)^(?:\(label))\\s*[:=]?\\s*([+-]?[0-9]+)$", in: row)
            if let number = hits.first { return (key, number) }
        }
        return nil
    }

    private static func isWhiteMode(_ raw: String) -> Bool {
        if !captures(#"(?i)^(?:kelvin\s*)?([0-9]{4,5})\s*K$"#, in: raw).isEmpty { return true }
        guard let spec = specs["whiteBalance"] else { return false }
        return normalizedValue(raw, for: spec) != nil
    }

    private static func whiteMode(_ raw: String, put: (String, String) -> Void) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let temp = captures(#"(?i)^(?:kelvin\s*)?([0-9]{4,5})\s*K$"#, in: s).first {
            put("whiteBalance", "Color temperature")
            put("colorTemperature", temp)
        } else {
            put("whiteBalance", s)
        }
    }

    private static func normalizedValue(_ raw: String, for spec: RecipeParameter) -> String? {
        var s = normalizedMinus(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if spec.bounds != nil {
            if spec.id == "colorTemperature" { s = s.replacingOccurrences(of: #"(?i)\s*K$"#, with: "", options: .regularExpression) }
            // OCR can put a space between an explicit sign and its digits.
            // Never invent a sign, and never repair ambiguous letter glyphs.
            s = s.replacingOccurrences(of: #"^([+-])\s+(?=[0-9])"#, with: "$1", options: .regularExpression)
            if s.hasPrefix("+") { s.removeFirst() }
            return s
        }
        if spec.id == "exposureNotes" { return s.isEmpty ? nil : String(s.prefix(160)) }
        let choice = canonical(s)
        let mappings: [String: [String: String]] = [
            "filmSimulation": ["classic negative":"Classic Neg.", "classic neg":"Classic Neg.", "nostalgic negative":"Nostalgic Neg.", "nostalgic neg":"Nostalgic Neg.", "velvia vivid":"Velvia", "provia standard":"Provia", "astia soft":"Astia", "eterna cinema":"Eterna", "pro negative hi":"Pro Neg. Hi", "pro negative std":"Pro Neg. Std", "acros yellow":"Acros + Ye", "acros red":"Acros + R", "acros green":"Acros + G"],
            "whiteBalance": ["auto ambience":"Auto Ambience Priority", "ambience priority":"Auto Ambience Priority", "auto white":"Auto White Priority", "white priority":"Auto White Priority", "kelvin":"Color temperature", "color temperature":"Color temperature", "colour temperature":"Color temperature", "sunny":"Daylight"],
            "dynamicRange": ["dr auto":"Auto","100":"DR100","200":"DR200","400":"DR400","dr 100":"DR100","dr 200":"DR200","dr 400":"DR400"],
        ]
        if let alias = mappings[spec.id]?[choice] { return alias }
        return spec.choices.first { canonical($0) == choice }
    }

    private static func normalizedMinus(_ s: String) -> String {
        s.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-").replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: "＋", with: "+")
    }
    private static func canonical(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: #"[().%/]+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            guard $0.numberOfRanges > 1, let r = Range($0.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }
    private static func firstRange(_ pattern: String, in text: String) -> Range<String.Index>? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return Range(match.range, in: text)
    }
}
