//
//  CubeLUTParser.swift
//  DuckDevelopCore
//
//  Pure Swift parser for standard Adobe / DaVinci Resolve `.cube` 3D LUT files.
//  Produces packed Float32 RGBA cube data ready for Core Image `CIColorCubeWithColorSpace`.
//

import Foundation

public struct ParsedCubeLUT: Sendable, Equatable {
    public let title: String
    public let dimension: Int
    public let domainMin: (Float, Float, Float)
    public let domainMax: (Float, Float, Float)
    /// Packed `dimension^3 * 4` Float32 RGBA values (red varies fastest, matching Apple `CIColorCubeWithColorSpace`).
    public let rgbaData: Data

    public static func == (lhs: ParsedCubeLUT, rhs: ParsedCubeLUT) -> Bool {
        lhs.title == rhs.title
            && lhs.dimension == rhs.dimension
            && lhs.domainMin == rhs.domainMin
            && lhs.domainMax == rhs.domainMax
            && lhs.rgbaData == rhs.rgbaData
    }
}

public enum CubeLUTError: Error, LocalizedError, Equatable {
    case missingSize
    case unsupported1DLUT
    case unsupportedDimension(Int)
    case invalidEntryCount(expected: Int, actual: Int)
    case invalidRow(Int)

    public var errorDescription: String? {
        switch self {
        case .missingSize:
            return "LUT file is missing LUT_3D_SIZE."
        case .unsupported1DLUT:
            return "1D .cube LUTs are not supported. Please choose a 3D LUT (LUT_3D_SIZE)."
        case .unsupportedDimension(let n):
            return "Unsupported 3D LUT dimension (\(n)). Expected 2...65."
        case .invalidEntryCount(let expected, let actual):
            return "LUT expected \(expected) color entries, found \(actual)."
        case .invalidRow(let line):
            return "Invalid RGB triplet on line \(line)."
        }
    }
}

public enum CubeLUTParser {
    public static func parse(url: URL) throws -> ParsedCubeLUT {
        let text = try String(contentsOf: url, encoding: .utf8)
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        return try parse(text: text, defaultTitle: fallbackTitle)
    }

    public static func parse(text: String, defaultTitle: String = "Untitled LUT") throws -> ParsedCubeLUT {
        var title = defaultTitle
        var dimension: Int?
        var domainMin: (Float, Float, Float) = (0, 0, 0)
        var domainMax: (Float, Float, Float) = (1, 1, 1)
        var floats: [Float] = []

        let sanitizedText = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let lines = sanitizedText.components(separatedBy: .newlines)
        for (lineIndex, rawLine) in lines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            if trimmed.hasPrefix("TITLE") {
                let rest = trimmed.dropFirst("TITLE".count).trimmingCharacters(in: .whitespaces)
                let cleaned = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !cleaned.isEmpty { title = cleaned }
                continue
            }
            if trimmed.hasPrefix("LUT_1D_SIZE") {
                throw CubeLUTError.unsupported1DLUT
            }
            if trimmed.hasPrefix("LUT_3D_SIZE") {
                let parts = trimmed.split(whereSeparator: \.isWhitespace)
                if parts.count >= 2, let n = Int(parts[1]) {
                    guard (2...65).contains(n) else {
                        throw CubeLUTError.unsupportedDimension(n)
                    }
                    dimension = n
                    floats.reserveCapacity(n * n * n * 4)
                }
                continue
            }
            if trimmed.hasPrefix("DOMAIN_MIN") {
                let parts = trimmed.split(whereSeparator: \.isWhitespace)
                if parts.count >= 4,
                   let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMin = (r, g, b)
                }
                continue
            }
            if trimmed.hasPrefix("DOMAIN_MAX") {
                let parts = trimmed.split(whereSeparator: \.isWhitespace)
                if parts.count >= 4,
                   let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMax = (r, g, b)
                }
                continue
            }
            // Skip other optional metadata headers (e.g., LUT_1D_SIZE, LUT_3D_INPUT_RANGE)
            if let first = trimmed.first, first.isLetter {
                continue
            }

            let parts = trimmed.split(whereSeparator: \.isWhitespace)
            guard parts.count >= 3,
                  let r = Float(parts[0]),
                  let g = Float(parts[1]),
                  let b = Float(parts[2]),
                  r.isFinite, g.isFinite, b.isFinite else {
                throw CubeLUTError.invalidRow(lineIndex + 1)
            }
            floats.append(min(1, max(0, r)))
            floats.append(min(1, max(0, g)))
            floats.append(min(1, max(0, b)))
            floats.append(1.0)
        }

        guard let dim = dimension else {
            throw CubeLUTError.missingSize
        }
        let expected = dim * dim * dim
        let actual = floats.count / 4
        guard actual == expected else {
            throw CubeLUTError.invalidEntryCount(expected: expected, actual: actual)
        }

        let data = floats.withUnsafeBufferPointer { buf in
            Data(buffer: buf)
        }
        return ParsedCubeLUT(
            title: title,
            dimension: dim,
            domainMin: domainMin,
            domainMax: domainMax,
            rgbaData: data
        )
    }
}
