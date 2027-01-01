//
//  RecipePasteMergerTests.swift
//  DuckDevelopTests
//

import Foundation
import Testing
@testable import DuckDevelopCore

@Suite("RecipePasteMerger")
struct RecipePasteMergerTests {
    private let template: [String: Any] = [
        "version": 1,
        "recipe": ["exposure": 0.5, "contrast": 10.0],
    ]

    @Test("No existing recipe uses the copied template")
    func missingTargetUsesTemplate() throws {
        let root = try RecipePasteMerger.merge(existingData: nil, templateRoot: template, targetName: "A.duckdevelop")
        let recipe = try #require(root["recipe"] as? [String: Any])
        #expect(recipe["exposure"] as? Double == 0.5)
    }

    @Test("Existing recipe keeps unrelated keys and takes copied values")
    func mergesIntoExistingRecipe() throws {
        let existing: [String: Any] = [
            "version": 1,
            "source": "keep-me",
            "recipe": ["exposure": -1.0, "crop": [0.1, 0.1, 0.9, 0.9]],
        ]
        let data = try JSONSerialization.data(withJSONObject: existing)
        let root = try RecipePasteMerger.merge(existingData: data, templateRoot: template, targetName: "B.duckdevelop")
        #expect(root["source"] as? String == "keep-me")
        let recipe = try #require(root["recipe"] as? [String: Any])
        #expect(recipe["exposure"] as? Double == 0.5)
        #expect(recipe["contrast"] as? Double == 10.0)
        #expect((recipe["crop"] as? [Double])?.count == 4)
    }

    @Test("Unparsable existing recipe throws instead of being replaced")
    func unparsableTargetThrows() throws {
        let corrupt = Data("{ not json".utf8)
        #expect(throws: RecipePasteMerger.MergeError.unreadableTarget("C.duckdevelop")) {
            _ = try RecipePasteMerger.merge(existingData: corrupt, templateRoot: template, targetName: "C.duckdevelop")
        }
        let noRecipe = try JSONSerialization.data(withJSONObject: ["version": 1])
        #expect(throws: RecipePasteMerger.MergeError.self) {
            _ = try RecipePasteMerger.merge(existingData: noRecipe, templateRoot: template, targetName: "C.duckdevelop")
        }
    }
}
