//
//  CubeLUTParser.swift
//  DuckDevelopCore
//
//  High-speed zero-allocation UTF-8 parser and file-stat-validated cache for
//  Adobe / DaVinci Resolve `.cube` 3D LUT files.
//  Produces packed Float32 RGBA cube data ready for Metal 3D textures and Core Image.
//

import Foundation
import os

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
    private struct CacheKey: Hashable {
        let path: String
        let size: Int64
        let mtimeNanos: Int64
    }

    private struct CacheState {
        var entries: [CacheKey: ParsedCubeLUT] = [:]
        var order: [CacheKey] = []
    }

    private static let cacheLock = OSAllocatedUnfairLock<CacheState>(initialState: CacheState())
    private static let maxCacheEntries = 16

    public static func clearCache() {
        cacheLock.withLock { state in
            state.entries.removeAll()
            state.order.removeAll()
        }
    }

    public static func parse(url: URL) throws -> ParsedCubeLUT {
        let stdPath = url.standardizedFileURL.path
        let attrs = try? FileManager.default.attributesOfItem(atPath: stdPath)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
        let mtimeNanos: Int64
        if let mdate = attrs?[.modificationDate] as? Date {
            mtimeNanos = Int64((mdate.timeIntervalSince1970 * 1_000_000_000.0).rounded())
        } else {
            mtimeNanos = -1
        }
        let key: CacheKey? = (fileSize >= 0 && mtimeNanos >= 0)
            ? CacheKey(path: stdPath, size: fileSize, mtimeNanos: mtimeNanos)
            : nil

        if let key {
            if let hit = cacheLock.withLock({ $0.entries[key] }) {
                return hit
            }
        }

        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        let parsed = try parse(data: data, defaultTitle: fallbackTitle)

        if let key {
            cacheLock.withLock { state in
                if state.entries[key] == nil {
                    state.order.append(key)
                    if state.order.count > maxCacheEntries {
                        let evicted = state.order.removeFirst()
                        state.entries.removeValue(forKey: evicted)
                    }
                }
                state.entries[key] = parsed
            }
        }
        return parsed
    }

    public static func parse(text: String, defaultTitle: String = "Untitled LUT") throws -> ParsedCubeLUT {
        var copy = text
        return try copy.withUTF8 { buf in
            try parseUTF8Buffer(buf, defaultTitle: defaultTitle)
        }
    }

    public static func parse(data: Data, defaultTitle: String = "Untitled LUT") throws -> ParsedCubeLUT {
        try data.withUnsafeBytes { raw in
            let buf = raw.bindMemory(to: UInt8.self)
            return try parseUTF8Buffer(buf, defaultTitle: defaultTitle)
        }
    }

    @inline(__always)
    private static func isSpace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0D || b == 0x0B || b == 0x0C
    }

    @inline(__always)
    private static func isLetter(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }

    /// Zero-allocation ASCII float parser (`[+-]?(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?`).
    @inline(__always)
    private static func scanFloat(
        _ ptr: UnsafePointer<UInt8>,
        pos: inout Int,
        end: Int
    ) -> Float? {
        while pos < end && isSpace(ptr[pos]) { pos += 1 }
        guard pos < end else { return nil }

        var sign: Double = 1.0
        let first = ptr[pos]
        if first == 0x2D { // '-'
            sign = -1.0
            pos += 1
        } else if first == 0x2B { // '+'
            pos += 1
        }

        var intPart: UInt64 = 0
        var digits = 0
        while pos < end {
            let d = ptr[pos] &- 0x30
            if d < 10 {
                if intPart < 1_000_000_000_000_000_000 {
                    intPart = intPart &* 10 &+ UInt64(d)
                }
                digits += 1
                pos += 1
            } else {
                break
            }
        }

        var fracPart: UInt64 = 0
        var fracDigits = 0
        if pos < end && ptr[pos] == 0x2E { // '.'
            pos += 1
            while pos < end {
                let d = ptr[pos] &- 0x30
                if d < 10 {
                    if fracDigits < 15 {
                        fracPart = fracPart &* 10 &+ UInt64(d)
                        fracDigits += 1
                    }
                    digits += 1
                    pos += 1
                } else {
                    break
                }
            }
        }

        guard digits > 0 else { return nil }

        var value = Double(intPart)
        if fracDigits > 0 {
            value += Double(fracPart) * pow10Neg(fracDigits)
        }

        if pos < end && (ptr[pos] == 0x65 || ptr[pos] == 0x45) { // 'e' / 'E'
            pos += 1
            var expSign = 1
            if pos < end && ptr[pos] == 0x2D {
                expSign = -1
                pos += 1
            } else if pos < end && ptr[pos] == 0x2B {
                pos += 1
            }
            var expVal = 0
            var expDigits = 0
            while pos < end {
                let d = ptr[pos] &- 0x30
                if d < 10 {
                    if expVal < 1000 {
                        expVal = expVal * 10 + Int(d)
                    }
                    expDigits += 1
                    pos += 1
                } else {
                    break
                }
            }
            guard expDigits > 0 else { return nil }
            value *= pow(10.0, Double(expSign * expVal))
        }

        // Token must end at whitespace or end-of-line (reject "1.2abc").
        if pos < end && !isSpace(ptr[pos]) {
            return nil
        }

        let result = Float(sign * value)
        return result.isFinite ? result : nil
    }

    @inline(__always)
    private static func pow10Neg(_ n: Int) -> Double {
        switch n {
        case 1: return 1e-1
        case 2: return 1e-2
        case 3: return 1e-3
        case 4: return 1e-4
        case 5: return 1e-5
        case 6: return 1e-6
        case 7: return 1e-7
        case 8: return 1e-8
        case 9: return 1e-9
        case 10: return 1e-10
        case 11: return 1e-11
        case 12: return 1e-12
        case 13: return 1e-13
        case 14: return 1e-14
        case 15: return 1e-15
        default: return pow(10.0, Double(-n))
        }
    }

    @inline(__always)
    private static func hasPrefix(
        _ ptr: UnsafePointer<UInt8>,
        start: Int,
        end: Int,
        _ literal: StaticString
    ) -> Bool {
        let len = literal.utf8CodeUnitCount
        guard end - start >= len else { return false }
        return literal.withUTF8Buffer { lit in
            for i in 0..<len {
                if ptr[start + i] != lit[i] { return false }
            }
            return true
        }
    }

    private static func parseUTF8Buffer(
        _ buf: UnsafeBufferPointer<UInt8>,
        defaultTitle: String
    ) throws -> ParsedCubeLUT {
        var title = defaultTitle
        var dimension: Int?
        var domainMin: (Float, Float, Float) = (0, 0, 0)
        var domainMax: (Float, Float, Float) = (1, 1, 1)
        var floats: [Float] = []

        let count = buf.count
        guard let ptr = buf.baseAddress, count > 0 else {
            throw CubeLUTError.missingSize
        }

        var idx = 0
        // Skip UTF-8 BOM (EF BB BF) if present
        if count >= 3 && ptr[0] == 0xEF && ptr[1] == 0xBB && ptr[2] == 0xBF {
            idx = 3
        }

        var lineNumber = 0
        while idx < count {
            lineNumber += 1
            let lineStart = idx
            while idx < count && ptr[idx] != 0x0A && ptr[idx] != 0x0D {
                idx += 1
            }
            let lineEnd = idx
            if idx < count {
                if ptr[idx] == 0x0D && idx + 1 < count && ptr[idx + 1] == 0x0A {
                    idx += 2
                } else {
                    idx += 1
                }
            }

            var s = lineStart
            while s < lineEnd && isSpace(ptr[s]) { s += 1 }
            var e = lineEnd
            while e > s && isSpace(ptr[e - 1]) { e -= 1 }
            if s >= e || ptr[s] == 0x23 { // empty or '#'
                continue
            }

            let first = ptr[s]
            // Fast path: 99.99% of lines start with a digit, '-', '+', or '.'
            if (first >= 0x30 && first <= 0x39) || first == 0x2D || first == 0x2B || first == 0x2E {
                var pos = s
                guard let r = scanFloat(ptr, pos: &pos, end: e),
                      let g = scanFloat(ptr, pos: &pos, end: e),
                      let b = scanFloat(ptr, pos: &pos, end: e) else {
                    throw CubeLUTError.invalidRow(lineNumber)
                }
                floats.append(min(1, max(0, r)))
                floats.append(min(1, max(0, g)))
                floats.append(min(1, max(0, b)))
                floats.append(1.0)
                continue
            }

            // Header keyword lines
            if hasPrefix(ptr, start: s, end: e, "TITLE") {
                var ts = s + 5
                while ts < e && isSpace(ptr[ts]) { ts += 1 }
                var te = e
                while ts < te && (ptr[ts] == 0x22 || ptr[ts] == 0x27) { ts += 1 }
                while te > ts && (ptr[te - 1] == 0x22 || ptr[te - 1] == 0x27) { te -= 1 }
                if ts < te {
                    let slice = UnsafeBufferPointer(start: ptr + ts, count: te - ts)
                    title = String(decoding: slice, as: UTF8.self)
                }
                continue
            }
            if hasPrefix(ptr, start: s, end: e, "LUT_1D_SIZE") {
                throw CubeLUTError.unsupported1DLUT
            }
            if hasPrefix(ptr, start: s, end: e, "LUT_3D_SIZE") {
                var pos = s + 11
                while pos < e && isSpace(ptr[pos]) { pos += 1 }
                var n = 0
                var hasDigits = false
                while pos < e {
                    let d = Int(ptr[pos]) - 48
                    if d >= 0 && d <= 9 {
                        n = n * 10 + d
                        hasDigits = true
                        pos += 1
                    } else {
                        break
                    }
                }
                if hasDigits {
                    guard (2...65).contains(n) else {
                        throw CubeLUTError.unsupportedDimension(n)
                    }
                    dimension = n
                    floats.reserveCapacity(n * n * n * 4)
                }
                continue
            }
            if hasPrefix(ptr, start: s, end: e, "DOMAIN_MIN") {
                var pos = s + 10
                if let r = scanFloat(ptr, pos: &pos, end: e),
                   let g = scanFloat(ptr, pos: &pos, end: e),
                   let b = scanFloat(ptr, pos: &pos, end: e) {
                    domainMin = (r, g, b)
                }
                continue
            }
            if hasPrefix(ptr, start: s, end: e, "DOMAIN_MAX") {
                var pos = s + 10
                if let r = scanFloat(ptr, pos: &pos, end: e),
                   let g = scanFloat(ptr, pos: &pos, end: e),
                   let b = scanFloat(ptr, pos: &pos, end: e) {
                    domainMax = (r, g, b)
                }
                continue
            }
            if isLetter(first) {
                continue
            }

            throw CubeLUTError.invalidRow(lineNumber)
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
