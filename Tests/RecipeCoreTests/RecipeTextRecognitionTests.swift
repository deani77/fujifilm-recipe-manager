import XCTest
@testable import RecipeCore

final class RecipeTextRecognitionTests: XCTestCase {
    func testCompleteWrittenRecipe() {
        let result = RecipeTextRecognition.parse("""
        A sample recipe title
        Film Simulation: Classic Negative
        Grain Effect: Weak, Small
        Color Chrome Effect: Strong
        Color Chrome FX Blue: Weak
        White Balance: Auto Ambience, +4 Red & -5 Blue
        Dynamic Range: DR Auto
        D Range Priority: Off
        Highlight: −2
        Shadow: +1.5
        Colour: +4
        Sharpness: 0
        High ISO NR: -4
        Clarity: 0
        Exposure Compensation: -1/3 EV
        """)
        let v = result.values.mapValues(\.displayText)
        XCTAssertEqual(v["filmSimulation"], "Classic Neg.")
        XCTAssertEqual(v["grainStrength"], "Weak")
        XCTAssertEqual(v["grainSize"], "Small")
        XCTAssertEqual(v["colorChrome"], "Strong")
        XCTAssertEqual(v["colorChromeBlue"], "Weak")
        XCTAssertEqual(v["whiteBalance"], "Auto Ambience Priority")
        XCTAssertEqual(v["wbShiftRed"], "4")
        XCTAssertEqual(v["wbShiftBlue"], "-5")
        XCTAssertEqual(v["dynamicRangePriority"], "Off")
        XCTAssertEqual(v["dynamicRange"], "Auto")
        XCTAssertEqual(v["highlight"], "-2")
        XCTAssertEqual(v["shadow"], "1.5")
        XCTAssertEqual(v["color"], "4")
        XCTAssertEqual(v["highISONoiseReduction"], "-4")
        XCTAssertEqual(v["exposureNotes"], "-1/3 EV")
        XCTAssertTrue(result.warnings.isEmpty, "\(result.warnings)")
        XCTAssertEqual(result.draft.name, "")
        XCTAssertEqual(result.draft.parameters, result.values)
    }

    func testWrappedFieldsAndKelvin() {
        let result = RecipeTextRecognition.parse("""
        • Film simulation
        ETERNA/Cinema
        WB: 5600K, R+2 B-3
        DR: 400%
        DR Priority: Off
        Grain effect: Off
        """)
        let v = result.values.mapValues(\.displayText)
        XCTAssertEqual(v["filmSimulation"], "Eterna")
        XCTAssertEqual(v["whiteBalance"], "Color temperature")
        XCTAssertEqual(v["colorTemperature"], "5600")
        XCTAssertEqual(v["wbShiftRed"], "2")
        XCTAssertEqual(v["wbShiftBlue"], "-3")
        XCTAssertEqual(v["dynamicRange"], "DR400")
        XCTAssertEqual(v["grainStrength"], "Off")
        XCTAssertTrue(result.warnings.isEmpty, "\(result.warnings)")
    }

    func testConflictsAndUnsupportedNeverGuess() {
        let result = RecipeTextRecognition.parse("""
        Film simulation: Forte Chrome
        Colour: +2
        Color: -3
        Color: +2
        Clarity: 50
        Clarity: 0
        Sharpness: -1/2
        WB shift: R+2 B-3
        WB red: 4
        D Range Priority: Off
        D Range Priority: Off
        """)
        XCTAssertNil(result.values["filmSimulation"])
        XCTAssertNil(result.values["color"])
        XCTAssertNil(result.values["clarity"])
        XCTAssertNil(result.values["sharpness"])
        XCTAssertNil(result.values["wbShiftRed"])
        XCTAssertEqual(result.values["wbShiftBlue"]?.displayText, "-3")
        XCTAssertEqual(result.values["dynamicRangePriority"]?.displayText, "Off")
        XCTAssertGreaterThanOrEqual(result.warnings.count, 5)
    }


    func testAdjacentWhiteBalancePairsCannotBorrowEachOthersNumbers() {
        for row in ["White Balance: Auto, +2 Red -3 Blue", "WB shift: R+2 B-3", "WB shift: +2R -3B", "WB shift: Red +2 Blue -3", "WB shift: R+2/B-3", "WB shift: +2R/-3B"] {
            let r = RecipeTextRecognition.parse(row)
            XCTAssertEqual(r.values["wbShiftRed"]?.displayText, "2", row)
            XCTAssertEqual(r.values["wbShiftBlue"]?.displayText, "-3", row)
        }
        for row in ["WB shift: 2", "WB shift: R+2.5", "WB shift: R+2/3", "WB shift: 2/3 Blue", "WB shift: +2 Red3", "WB shift: +2 Red:3", "White Balance: Auto, +2 Red3"] {
            let r = RecipeTextRecognition.parse(row)
            XCTAssertTrue(r.values.isEmpty, row)
            XCTAssertFalse(r.warnings.isEmpty, row)
        }
    }

    func testMissingAndOversizedInputsAreNotRecipes() {
        XCTAssertTrue(RecipeTextRecognition.parse("A beautiful sunset\n500mm\nC1").values.isEmpty)
        let oversized = RecipeTextRecognition.parse(String(repeating: "a", count: 33000))
        XCTAssertTrue(oversized.values.isEmpty)
        XCTAssertFalse(oversized.warnings.isEmpty)
        let wrapped = RecipeTextRecognition.parse("Film simulation:\nClarity: 0")
        XCTAssertNil(wrapped.values["filmSimulation"])
        XCTAssertEqual(wrapped.values["clarity"]?.displayText, "0")
        XCTAssertFalse(wrapped.warnings.isEmpty)
    }
    func testIndependentRecipeColumnsAndWBWithoutMode() {
        let result = RecipeTextRecognition.parse("""
        Film Simulation: Classic Chrome DR: DR400
        Grain Effect: Strong, Small Highlight: -1 /Shadow: +1
        Color Chrome Effect: Strong Color: +4
        Color Chrome FX Blue: Weak Noise Reduction: -4
        WB. : R+3, B+5 Sharpening: -1
        Clarity: -3
        """)
        let values = result.values.mapValues(\.displayText)
        XCTAssertEqual(values, ["filmSimulation": "Classic Chrome", "dynamicRange": "DR400", "grainStrength": "Strong", "grainSize": "Small", "highlight": "-1", "shadow": "1", "colorChrome": "Strong", "color": "4", "colorChromeBlue": "Weak", "highISONoiseReduction": "-4", "wbShiftRed": "3", "wbShiftBlue": "5", "sharpness": "-1", "clarity": "-3"])
        XCTAssertNil(result.values["whiteBalance"])
        XCTAssertEqual(result.warnings, ["White balance mode not specified. Choose manually."])
    }

    func testMultipleLabelsRetainConflictsAndDoNotInferUnlabelledValues() {
        let result = RecipeTextRecognition.parse("Color: +2 Color: -3 Clarity: 0\nHighlight: -O.5 / Shadow: 1\nWB: R+2.5 B-3")
        XCTAssertNil(result.values["color"])
        XCTAssertNil(result.values["highlight"])
        XCTAssertNil(result.values["wbShiftRed"])
        XCTAssertNil(result.values["wbShiftBlue"])
        XCTAssertEqual(result.values["clarity"]?.displayText, "0")
        XCTAssertEqual(result.values["shadow"]?.displayText, "1")
        XCTAssertTrue(RecipeTextRecognition.parse("A sign Color: +4").values.isEmpty)
    }
    func testFourColumnCardWithoutPunctuation() {
        let result = RecipeTextRecognition.parse("""
        Film Simulation Classic Negative Highlight -1
        Dynamic Range DR400 Shadow +1
        White Balance Auto White Priority Color +2
        WB Shift R-3/B-1 Sharpness 0
        Grain Effect Weak / Large High ISO NR -4
        Color Chrome Effect Weak Clarity +2
        Color Chrome FX Blue Weak
        """)
        XCTAssertEqual(result.values.mapValues(\.displayText), ["filmSimulation":"Classic Neg.", "dynamicRange":"DR400", "whiteBalance":"Auto White Priority", "wbShiftRed":"-3", "wbShiftBlue":"-1", "grainStrength":"Weak", "grainSize":"Large", "colorChrome":"Weak", "colorChromeBlue":"Weak", "highlight":"-1", "shadow":"1", "color":"2", "sharpness":"0", "highISONoiseReduction":"-4", "clarity":"2"])
        XCTAssertTrue(result.warnings.isEmpty, "\(result.warnings)")
    }

    func testMissingNumericColumnDoesNotInvalidateLeftValue() {
        let result = RecipeTextRecognition.parse("WB Shift R-3/B-1 Sharpness\nGrain Effect Weak / Large High ISO NR - 4\nWhite Balance Color temperature")
        XCTAssertEqual(result.values["wbShiftRed"]?.displayText,"-3")
        XCTAssertEqual(result.values["wbShiftBlue"]?.displayText,"-1")
        XCTAssertNil(result.values["sharpness"])
        XCTAssertEqual(result.values["highISONoiseReduction"]?.displayText,"-4")
        XCTAssertEqual(result.values["whiteBalance"]?.displayText,"Color temperature")
        XCTAssertTrue(result.warnings.contains { $0.contains("Sharpness") })
    }
}
