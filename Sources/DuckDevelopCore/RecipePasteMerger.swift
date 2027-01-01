//
//  RecipePasteMerger.swift
//  DuckDevelopCore
//
//  Merges copied develop settings into another photo's `.duckdevelop` recipe JSON for
//  Paste-to-filmstrip, refusing to overwrite an existing recipe it cannot parse.
//

import Foundation

public enum RecipePasteMerger {
    public enum MergeError: Error, LocalizedError, Equatable {
        /// The target already has a `.duckdevelop` file that is not valid recipe JSON.
        case unreadableTarget(String)

        public var errorDescription: String? {
            switch self {
            case .unreadableTarget(let name):
                return "\(name) could not be read, so it was left unchanged"
            }
        }
    }

    /// Returns the recipe JSON root to write for the paste target.
    ///
    /// - Parameters:
    ///   - existingData: the target's current `.duckdevelop` bytes, or `nil` when it has none.
    ///   - templateRoot: the sanitized copied recipe root (containing a `"recipe"` object).
    ///   - targetName: file name used in the error message.
    /// - Throws: `MergeError.unreadableTarget` when `existingData` is not a recipe object,
    ///   so a damaged or unknown-format file is never replaced.
    public static func merge(
        existingData: Data?,
        templateRoot: [String: Any],
        targetName: String
    ) throws -> [String: Any] {
        guard let existingData else { return templateRoot }
        guard let copiedRecipe = templateRoot["recipe"] as? [String: Any],
              let existingObj = (try? JSONSerialization.jsonObject(with: existingData)) as? [String: Any],
              var existingRecipe = existingObj["recipe"] as? [String: Any] else {
            throw MergeError.unreadableTarget(targetName)
        }
        for (k, v) in copiedRecipe {
            existingRecipe[k] = v
        }
        var destRoot = existingObj
        destRoot["recipe"] = existingRecipe
        return destRoot
    }
}
