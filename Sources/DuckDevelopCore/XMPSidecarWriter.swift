import Foundation

/// Pure XMP XML updating helpers for rating and pick/reject flags.
/// Handles attribute-form (single- and double-quoted) and element-form tags so updating
/// existing sidecars never leaves stale or duplicate tags behind.
public enum XMPSidecarWriter {
    /// Updates `xmp:Rating`, `digiKam:PickLabel`, and `xmp:Label` in an existing XMP document
    /// (containing `<rdf:Description`), or builds a new minimal XMP packet if `existingXML` is nil
    /// or lacks `<rdf:Description`.
    public static func updatedXML(
        existingXML: String?,
        rating: Int,
        pickLabel: Int,
        label: String
    ) -> String {
        if var text = existingXML, text.contains("<rdf:Description") {
            text = ensureXmlns(in: text, prefix: "xmp", uri: "http://ns.adobe.com/xap/1.0/")
            text = ensureXmlns(in: text, prefix: "digiKam", uri: "http://www.digikam.org/ns/1.0/")
            text = replaceOrInsert(in: text, key: "xmp:Rating", value: "\(rating)")
            text = replaceOrInsert(in: text, key: "digiKam:PickLabel", value: "\(pickLabel)")
            if !label.isEmpty {
                text = replaceOrInsert(in: text, key: "xmp:Label", value: label)
            } else {
                text = removeKey(in: text, key: "xmp:Label")
            }
            return text
        }
        return """
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:digiKam="http://www.digikam.org/ns/1.0/"
            xmp:Rating="\(rating)"
            digiKam:PickLabel="\(pickLabel)"\(label.isEmpty ? "" : "\n            xmp:Label=\"\(label)\"")/>
         </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """
    }

    public static func ensureXmlns(in text: String, prefix: String, uri: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: prefix)
        let pattern = #"xmlns:"# + escaped + #"\s*="#
        if let regex = try? NSRegularExpression(pattern: pattern),
           regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
            return text
        }
        if let range = text.range(of: "<rdf:Description") {
            var copy = text
            copy.insert(contentsOf: " xmlns:\(prefix)=\"\(uri)\"", at: range.upperBound)
            return copy
        }
        return text
    }

    /// Removes both attribute-form (`key="..."` / `key='...'`) and element-form (`<key>...</key>`)
    /// representations of `key`.
    public static func removeKey(in text: String, key: String) -> String {
        var result = removeElements(in: text, key: key)
        result = removeAttributes(in: result, key: key)
        return result
    }

    /// Replaces any existing attribute-form (`key="..."` / `key='...'`) or element-form
    /// (`<key>...</key>`) occurrences of `key` with a single canonical `key="value"` attribute
    /// on `<rdf:Description>`.
    public static func replaceOrInsert(in text: String, key: String, value: String) -> String {
        // Strip element-form tags first so no stale `<xmp:Rating>old</xmp:Rating>` remains.
        var result = removeElements(in: text, key: key)
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        let attrPattern = #"(?<=\s)"# + escapedKey + #"=(?:"[^"]*"|'[^']*')"#
        if let regex = try? NSRegularExpression(pattern: attrPattern) {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result))
            if let first = matches.first, let firstRange = Range(first.range, in: result) {
                // Remove any duplicate attributes after the first (in reverse order)
                for dup in matches.dropFirst().reversed() {
                    if let dupRange = Range(dup.range, in: result) {
                        result.removeSubrange(dupRange)
                    }
                }
                result.replaceSubrange(firstRange, with: "\(key)=\"\(value)\"")
                return result
            }
        }
        if let range = result.range(of: "<rdf:Description") {
            result.insert(contentsOf: " \(key)=\"\(value)\"", at: range.upperBound)
        }
        return result
    }

    private static func removeElements(in text: String, key: String) -> String {
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        let elemPattern = #"[ \t]*<"# + escapedKey + #"(?:\s[^>]*)?>[^<]*</"# + escapedKey + #">[ \t]*\r?\n?"#
        guard let regex = try? NSRegularExpression(pattern: elemPattern) else { return text }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: ""
        )
    }

    private static func removeAttributes(in text: String, key: String) -> String {
        let escapedKey = NSRegularExpression.escapedPattern(for: key)
        let attrPattern = #"\s+"# + escapedKey + #"=(?:"[^"]*"|'[^']*')"#
        guard let regex = try? NSRegularExpression(pattern: attrPattern) else { return text }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: ""
        )
    }
}
