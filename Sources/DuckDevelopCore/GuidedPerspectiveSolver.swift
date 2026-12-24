//
//  GuidedPerspectiveSolver.swift
//  DuckDevelopCore
//
//  Pure-math Upright / Guided Perspective solver (#8).
//  Given 2..4 user-drawn guide lines in normalized [0, 1]^2 photo coordinates
//  along edges that should be strictly vertical or strictly horizontal, solves
//  for RAWmakase's native Transform parameters (`vertical`, `horizontal`, `rotate`, `scale`).
//

import Foundation

public struct PerspectiveGuideLine: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var x0: Float
    public var y0: Float
    public var x1: Float
    public var y1: Float

    public init(id: UUID = UUID(), x0: Float, y0: Float, x1: Float, y1: Float) {
        self.id = id
        self.x0 = x0
        self.y0 = y0
        self.x1 = x1
        self.y1 = y1
    }

    public var isVertical: Bool {
        abs(y1 - y0) >= abs(x1 - x0)
    }

    public var length: Float {
        hypot(x1 - x0, y1 - y0)
    }
}

public struct GuidedPerspectiveSolution: Equatable, Sendable {
    /// RAWmakase `transform_vertical` (`-100...100` mapped to control range)
    public let vertical: Float
    /// RAWmakase `transform_horizontal`
    public let horizontal: Float
    /// RAWmakase `transform_rotate` (degrees)
    public let rotate: Float
    /// Auto-scale to hide blank corners (`1.0...1.35`)
    public let scale: Float

    public init(vertical: Float, horizontal: Float, rotate: Float, scale: Float) {
        self.vertical = vertical
        self.horizontal = horizontal
        self.rotate = rotate
        self.scale = scale
    }
}

public enum GuidedPerspectiveSolver {
    /// Solves for vertical/horizontal keystone tilt + rotation from 2..4 guide lines.
    /// Returns `nil` if fewer than 2 valid guide lines are provided.
    public static func solve(
        guides: [PerspectiveGuideLine],
        aspectRatio: Float = 1.5
    ) -> GuidedPerspectiveSolution? {
        let valid = guides.filter { $0.length > 0.03 }
        guard valid.count >= 2 else { return nil }

        let aspect = max(0.25, aspectRatio)
        let verticals = valid.filter { $0.isVertical }
        let horizontals = valid.filter { !$0.isVertical }

        var verticalKeystone: Float = 0
        var horizontalKeystone: Float = 0
        var rotateDeg: Float = 0

        // 1. Vertical guides:
        //    - Common lean (average angle from vertical) -> Rotation
        //    - Opposite convergence (left leaning right, right leaning left) -> Vertical Keystone
        if verticals.count >= 2 {
            // Sort left-to-right by midpoint X
            let sorted = verticals.sorted { (($0.x0 + $0.x1) * 0.5) < (($1.x0 + $1.x1) * 0.5) }
            var slopes: [(midX: Float, slopeDxDy: Float)] = []
            for g in sorted {
                // Orient top-to-bottom (y1 > y0)
                let (tx, ty, bx, by) = g.y1 >= g.y0 ? (g.x0, g.y0, g.x1, g.y1) : (g.x1, g.y1, g.x0, g.y0)
                let dx = (bx - tx) * aspect
                let dy = max(1e-4, by - ty)
                slopes.append((midX: (tx + bx) * 0.5, slopeDxDy: dx / dy))
            }
            let (convergence, avgSlope) = Self.fitSlopeAndMean(
                positions: slopes.map { $0.midX * aspect },
                values: slopes.map(\.slopeDxDy)
            )
            verticalKeystone = max(-100, min(100, convergence * 45.0))

            // Average lean gives rotation correction
            rotateDeg = max(-15, min(15, atan(avgSlope) * (180.0 / .pi)))
        } else if verticals.count == 1 {
            let g = verticals[0]
            let (tx, ty, bx, by) = g.y1 >= g.y0 ? (g.x0, g.y0, g.x1, g.y1) : (g.x1, g.y1, g.x0, g.y0)
            let dx = (bx - tx) * aspect
            let dy = max(1e-4, by - ty)
            rotateDeg = max(-15, min(15, atan(dx / dy) * (180.0 / .pi)))
        }

        // 2. Horizontal guides:
        //    - Common tilt -> Rotation (averaged with vertical rotation if both exist)
        //    - Convergence top-vs-bottom -> Horizontal Keystone
        if horizontals.count >= 2 {
            let sorted = horizontals.sorted { (($0.y0 + $0.y1) * 0.5) < (($1.y0 + $1.y1) * 0.5) }
            var slopes: [(midY: Float, slopeDyDx: Float)] = []
            for g in sorted {
                // Orient left-to-right (x1 > x0)
                let (lx, ly, rx, ry) = g.x1 >= g.x0 ? (g.x0, g.y0, g.x1, g.y1) : (g.x1, g.y1, g.x0, g.y0)
                let dx = max(1e-4, (rx - lx) * aspect)
                let dy = ry - ly
                slopes.append((midY: (ly + ry) * 0.5, slopeDyDx: dy / dx))
            }
            let (convergence, avgSlope) = Self.fitSlopeAndMean(
                positions: slopes.map(\.midY),
                values: slopes.map(\.slopeDyDx)
            )
            horizontalKeystone = max(-100, min(100, -convergence * 45.0))

            let horizRot = max(-15, min(15, -atan(avgSlope) * (180.0 / .pi)))
            rotateDeg = verticals.isEmpty ? horizRot : (rotateDeg + horizRot) * 0.5
        } else if horizontals.count == 1 && verticals.count < 2 {
            let g = horizontals[0]
            let (lx, ly, rx, ry) = g.x1 >= g.x0 ? (g.x0, g.y0, g.x1, g.y1) : (g.x1, g.y1, g.x0, g.y0)
            let dx = max(1e-4, (rx - lx) * aspect)
            let dy = ry - ly
            let horizRot = max(-15, min(15, -atan(dy / dx) * (180.0 / .pi)))
            rotateDeg = verticals.isEmpty ? horizRot : (rotateDeg + horizRot) * 0.5
        }

        // Gentle auto-scale to avoid empty black corners
        let mag = (abs(verticalKeystone) + abs(horizontalKeystone)) / 100.0 + abs(rotateDeg) / 45.0
        let scale = min(1.35, 1.0 + mag * 0.14)

        return GuidedPerspectiveSolution(
            vertical: verticalKeystone,
            horizontal: horizontalKeystone,
            rotate: rotateDeg,
            scale: scale
        )
    }

    /// Least-squares linear fit `value(pos) ≈ mean + slope * (pos - meanPos)` across 2+ guides.
    /// For 2 guides, reduces identically to `(v1 - v0) / max(0.12, p1 - p0)` and `(v0 + v1) / 2`.
    private static func fitSlopeAndMean(positions: [Float], values: [Float]) -> (slope: Float, mean: Float) {
        let n = Float(positions.count)
        guard n >= 2 else { return (0, values.first ?? 0) }
        let meanP = positions.reduce(0, +) / n
        let meanV = values.reduce(0, +) / n
        var num: Float = 0
        var den: Float = 0
        for i in 0..<positions.count {
            let dp = positions[i] - meanP
            num += dp * (values[i] - meanV)
            den += dp * dp
        }
        // Floor denominator analogously to span >= 0.12 so nearly-coincident guides don't explode
        let minDen: Float = 0.5 * 0.12 * 0.12 * (n / 2.0)
        let slope = den >= minDen ? (num / den) : (num / max(minDen, 1e-6))
        return (slope, meanV)
    }
}
