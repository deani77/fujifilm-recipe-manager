import XCTest
import UIKit
import RecipeCore
@testable import RecipeManagerMobile

final class MobileRecipeOCRTests: XCTestCase {
    func testVisionRecognizesActualSyntheticRecipeImage() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let canvas = UIGraphicsImageRenderer(size: CGSize(width: 1500, height: 800), format: format)
        let data = canvas.pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1500, height: 800))
            let lines = ["Film Simulation: Classic Chrome", "Color: +2", "Clarity: 0", "Dynamic Range Priority: Off", "Highlight: -1"]
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 60, y: 70 + 125 * index),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 52), .foregroundColor: UIColor.black])
            }
        }
        let recognized = try MobileRecipeOCR.recognize(data)
        let result = RecipeTextRecognition.parse(recognized)
        XCTAssertEqual(result.values["filmSimulation"]?.displayText, "Classic Chrome", recognized)
        XCTAssertEqual(result.values["color"]?.displayText, "2", recognized)
        XCTAssertEqual(result.values["clarity"]?.displayText, "0", recognized)
        XCTAssertEqual(result.values["dynamicRangePriority"]?.displayText, "Off", recognized)
        XCTAssertEqual(result.values["highlight"]?.displayText, "-1", recognized)
    }


    func testLayoutPairsColumnsByGeometryAndLeavesObscuredValuesBlank() {
        let observations: [(String, CGRect)] = [
            ("WHITE BALANCE", CGRect(x: 0.08, y: 0.80, width: 0.3, height: 0.04)),
            ("WB SHIFT", CGRect(x: 0.08, y: 0.70, width: 0.2, height: 0.04)),
            ("SHADOWS", CGRect(x: 0.08, y: 0.60, width: 0.2, height: 0.04)),
            ("CLARITY", CGRect(x: 0.08, y: 0.50, width: 0.2, height: 0.04)),
            ("6500 K", CGRect(x: 0.74, y: 0.801, width: 0.18, height: 0.038)),
            ("R +2 / B -1", CGRect(x: 0.66, y: 0.698, width: 0.26, height: 0.043)),
            ("-O.5", CGRect(x: 0.82, y: 0.601, width: 0.10, height: 0.04))
        ]
        let text = MobileRecipeOCR.textInVisualRows(observations)
        let result = RecipeTextRecognition.parse(text)
        XCTAssertEqual(result.values["colorTemperature"]?.displayText, "6500")
        XCTAssertEqual(result.values["wbShiftRed"]?.displayText, "2")
        XCTAssertEqual(result.values["wbShiftBlue"]?.displayText, "-1")
        XCTAssertNil(result.values["shadow"], "Ambiguous OCR characters must not be guessed")
        XCTAssertNil(result.values["clarity"], "Obscured value must remain blank")
        XCTAssertTrue(result.warnings.contains { $0.contains("Shadow tone") })
        XCTAssertTrue(result.warnings.contains { $0.contains("Clarity") })
    }

    func testVisionRecognizesTwoColumnRecipeCard() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let canvas = UIGraphicsImageRenderer(size: CGSize(width: 1500, height: 800), format: format)
        let pairs = [("FILM SIMULATION", "Classic Negative"), ("WHITE BALANCE", "6500 K"), ("WB SHIFT", "R +2 / B -1"), ("GRAIN EFFECT", "Weak / Large"), ("SHADOWS", "-0.5")]
        let data = canvas.pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1500, height: 800))
            for (index, pair) in pairs.enumerated() {
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 48), .foregroundColor: UIColor.black]
                let y = 65 + 142 * index
                (pair.0 as NSString).draw(at: CGPoint(x: 60, y: y), withAttributes: attrs)
                (pair.1 as NSString).draw(at: CGPoint(x: 950, y: y), withAttributes: attrs)
            }
        }
        let recognized = try MobileRecipeOCR.recognize(data)
        let parsed = RecipeTextRecognition.parse(recognized)
        XCTAssertEqual(parsed.values["filmSimulation"]?.displayText, "Classic Neg.", recognized)
        XCTAssertEqual(parsed.values["colorTemperature"]?.displayText, "6500", recognized)
        XCTAssertEqual(parsed.values["wbShiftBlue"]?.displayText, "-1", recognized)
        XCTAssertEqual(parsed.values["grainStrength"]?.displayText, "Weak", recognized)
        XCTAssertEqual(parsed.values["grainSize"]?.displayText, "Large", recognized)
    }

    func testUnreadableDataIsRejected() {
        XCTAssertThrowsError(try MobileRecipeOCR.recognize(Data("Not an image".utf8)))
    }
    func testVisionRecognizesIndependentTwoColumnOverlay() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let canvas = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 1940), format: format)
        let left = ["Film Simulation: Classic Chrome", "Grain Effect: Strong, Small", "Color Chrome Effect: Strong", "Color Chrome FX Blue: Weak", "WB. : R+3, B+5"]
        let right = ["DR: DR400", "Highlight: -1 /Shadow: +1", "Color: +4", "Noise Reduction: -4", "Sharpening: -1", "Clarity: -3"]
        let data = canvas.pngData { context in
            UIColor.black.setFill(); context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1940))
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 37), .foregroundColor: UIColor.white]
            for (x, lines) in [(70, left), (855, right)] {
                for (index, line) in lines.enumerated() {
                    (line as NSString).draw(at: CGPoint(x: x, y: 1470 + 60 * index), withAttributes: attrs)
                }
            }
        }
        let text = try MobileRecipeOCR.recognize(data)
        let result = RecipeTextRecognition.parse(text)
        XCTAssertEqual(result.values.count, 14, text + "\n" + result.warnings.joined(separator: "\n"))
        XCTAssertEqual(result.values["filmSimulation"]?.displayText, "Classic Chrome", text)
        XCTAssertEqual(result.values["dynamicRange"]?.displayText, "DR400", text)
        XCTAssertEqual(result.values["highlight"]?.displayText, "-1", text)
        XCTAssertEqual(result.values["shadow"]?.displayText, "1", text)
        XCTAssertEqual(result.values["wbShiftRed"]?.displayText, "3", text)
        XCTAssertEqual(result.values["wbShiftBlue"]?.displayText, "5", text)
        XCTAssertNil(result.values["whiteBalance"])
    }
    func testVisionRecognizesFourColumnCard() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let canvas = UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 2000), format: format)
        let rows = [["Film Simulation", "Classic Negative", "Highlight", "-1"], ["Dynamic Range", "DR400", "Shadow", "+1"], ["White Balance", "Auto White Priority", "Color", "+2"], ["WB Shift", "R -3 / B -1", "Sharpness", "0"], ["Grain Effect", "Weak / Large", "High ISO NR", "-4"], ["Color Chrome Effect", "Weak", "Clarity", "+2"], ["Color Chrome FX Blue", "Weak", "", ""]]
        let data = canvas.pngData { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 1600, height: 2000))
            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 32), .foregroundColor: UIColor.black]
            for (index, row) in rows.enumerated() {
                for (x, value) in zip([55, 505, 925, 1495], row) where !value.isEmpty {
                    (value as NSString).draw(at: CGPoint(x: x, y: 1300 + index * 78), withAttributes: attrs)
                }
            }
        }
        let text = try MobileRecipeOCR.recognize(data)
        let parsed = RecipeTextRecognition.parse(text)
        let expected = ["filmSimulation":"Classic Neg.", "dynamicRange":"DR400", "whiteBalance":"Auto White Priority", "wbShiftRed":"-3", "wbShiftBlue":"-1", "grainStrength":"Weak", "grainSize":"Large", "colorChrome":"Weak", "colorChromeBlue":"Weak", "highlight":"-1", "shadow":"1", "color":"2", "sharpness":"0", "highISONoiseReduction":"-4", "clarity":"2"]
        // Vision sometimes omits the single isolated digit 0. Every detected
        // value must be correct; if it omits sharpness, warn rather than guess.
        let actual = parsed.values.mapValues(\.displayText)
        var required = expected
        if actual["sharpness"] == nil {
            required.removeValue(forKey: "sharpness")
            XCTAssertTrue(parsed.warnings.contains { $0.contains("Sharpness") }, text)
        }
        XCTAssertEqual(actual, required, text + "\n" + parsed.warnings.joined(separator: "\n"))
    }
}
