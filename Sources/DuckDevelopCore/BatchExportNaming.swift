import Foundation

/// Deduplicates output filenames for batch exports when multiple filmstrip items share
/// the same `baseName` (including case-insensitive collisions on macOS APFS).
public enum BatchExportNaming {
    /// Returns one unique `<stem>.<ext>` filename per input `baseName`, preserving order.
    /// Collisions append `-2`, `-3`, ... (skipping any stem already taken).
    public static func uniqueFileNames(baseNames: [String], fileExtension: String) -> [String] {
        var usedKeys: Set<String> = []
        usedKeys.reserveCapacity(baseNames.count)
        var result: [String] = []
        result.reserveCapacity(baseNames.count)

        for rawBase in baseNames {
            let base = rawBase.isEmpty ? "Export" : rawBase
            let baseKey = base.lowercased()
            if !usedKeys.contains(baseKey) {
                usedKeys.insert(baseKey)
                result.append("\(base).\(fileExtension)")
            } else {
                var suffix = 2
                while usedKeys.contains("\(base)-\(suffix)".lowercased()) {
                    suffix += 1
                }
                let candidate = "\(base)-\(suffix)"
                usedKeys.insert(candidate.lowercased())
                result.append("\(candidate).\(fileExtension)")
            }
        }
        return result
    }
}
