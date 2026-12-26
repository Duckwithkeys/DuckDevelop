//
//  WaveformEngine.swift
//  DuckDevelop
//
//  Fast RGB Histogram + RGB Parade / Luma Waveform computed straight from
//  RAWmakase's live RGBA frame buffer.
//

import CoreGraphics
import Foundation

struct ScopeData: Sendable {
    let redHist: [Float]      // 128 bins 0...1
    let greenHist: [Float]
    let blueHist: [Float]
    let lumaHist: [Float]
    let waveCols: Int         // e.g. 96 columns
    let waveRows: Int         // e.g. 48 rows
    let waveR: [Float]        // waveCols * waveRows normalized 0...1
    let waveG: [Float]
    let waveB: [Float]
    let shadowClipFraction: Float
    let highlightClipFraction: Float

    static func compute(rgba: Data, width: Int, height: Int) -> ScopeData? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        let cols = 96
        let rows = 48
        var rH = [Float](repeating: 0, count: 128)
        var gH = [Float](repeating: 0, count: 128)
        var bH = [Float](repeating: 0, count: 128)
        var lH = [Float](repeating: 0, count: 128)
        var wR = [Float](repeating: 0, count: cols * rows)
        var wG = [Float](repeating: 0, count: cols * rows)
        var wB = [Float](repeating: 0, count: cols * rows)

        let stepX = max(1, width / 256)
        let stepY = max(1, height / 192)
        var sampleCount = 0
        var shadowClipCount = 0
        var highlightClipCount = 0

        rgba.withUnsafeBytes { rawBuf in
            guard let ptr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            for y in stride(from: 0, to: height, by: stepY) {
                let rowOffset = y * width * 4
                for x in stride(from: 0, to: width, by: stepX) {
                    let idx = rowOffset + x * 4
                    let r = Int(ptr[idx])
                    let g = Int(ptr[idx + 1])
                    let b = Int(ptr[idx + 2])
                    let l = min(255, max(0, (r * 54 + g * 183 + b * 19) >> 8))
                    sampleCount += 1
                    let peak = max(r, max(g, b))
                    let trough = min(r, min(g, b))
                    if peak >= 253 { highlightClipCount += 1 }
                    if peak <= 2 && trough <= 1 { shadowClipCount += 1 }

                    rH[r >> 1] += 1
                    gH[g >> 1] += 1
                    bH[b >> 1] += 1
                    lH[l >> 1] += 1

                    let col = min(cols - 1, (x * cols) / width)
                    let rRow = min(rows - 1, (r * rows) / 256)
                    let gRow = min(rows - 1, (g * rows) / 256)
                    let bRow = min(rows - 1, (b * rows) / 256)
                    wR[rRow * cols + col] += 1
                    wG[gRow * cols + col] += 1
                    wB[bRow * cols + col] += 1
                }
            }
        }

        func normHist(_ arr: [Float]) -> [Float] {
            let inner = arr.count > 2 ? (arr[1..<(arr.count - 1)].max() ?? 1) : 1
            let scale = max(inner, 1)
            return arr.map { min($0 / scale, 1.0) }
        }

        func normWave(_ arr: [Float]) -> [Float] {
            let peak = max(arr.max() ?? 1, 1)
            let denom = log1p(peak)
            return arr.map { min(log1p($0) / denom, 1.0) }
        }

        let totalSamples = Float(max(1, sampleCount))
        return ScopeData(
            redHist: normHist(rH),
            greenHist: normHist(gH),
            blueHist: normHist(bH),
            lumaHist: normHist(lH),
            waveCols: cols,
            waveRows: rows,
            waveR: normWave(wR),
            waveG: normWave(wG),
            waveB: normWave(wB),
            shadowClipFraction: Float(shadowClipCount) / totalSamples,
            highlightClipFraction: Float(highlightClipCount) / totalSamples
        )
    }
}
