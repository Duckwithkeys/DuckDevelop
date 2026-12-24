//
//  DuckGlassStyle.swift
//  DuckDevelop
//
//  Matches DuckSort's macOS 26 Liquid Glass design language with native
//  `.glassEffect(...)` on macOS 26+ and translucent material + specular
//  hairline rim fallback on macOS 15.
//

import SwiftUI

enum DuckTheme {
    static let canvasBackground = Color(red: 0.145, green: 0.145, blue: 0.152)
    static let editedBadgeFill = Color(red: 1.0, green: 0.72, blue: 0.22)     // #FFB838 — use black glyph (12.17:1)
    static let rawBadgeFill = Color(red: 0.0, green: 0.376, blue: 0.875)      // #0060DF — use white text (~5.6:1)
    static let renderedBadgeFill = Color(red: 0.106, green: 0.490, blue: 0.216) // #1B7D37 — use white text (~5.2:1)
}

private struct DuckGlassCapsuleModifier: ViewModifier {
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if interactive {
                content.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content.glassEffect(.regular, in: .capsule)
            }
        } else {
            let strokeOpacity: Double = colorSchemeContrast == .increased ? 0.55 : 0.22
            let strokeWidth: CGFloat = colorSchemeContrast == .increased ? 1.25 : 0.75
            if reduceTransparency {
                content
                    .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(strokeOpacity + 0.3), lineWidth: strokeWidth))
            } else {
                content
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(strokeOpacity), lineWidth: strokeWidth))
            }
        }
    }
}

private struct DuckGlassPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let strokeOpacity: Double = colorSchemeContrast == .increased ? 0.55 : 0.18
            let strokeWidth: CGFloat = colorSchemeContrast == .increased ? 1.25 : 0.75
            if reduceTransparency {
                content
                    .background(Color(nsColor: .windowBackgroundColor), in: shape)
                    .overlay(shape.strokeBorder(Color(nsColor: .separatorColor).opacity(strokeOpacity + 0.3), lineWidth: strokeWidth))
                    .shadow(color: .black.opacity(0.32), radius: 16, y: 6)
            } else {
                content
                    .background(.regularMaterial, in: shape)
                    .overlay(shape.strokeBorder(.white.opacity(strokeOpacity), lineWidth: strokeWidth))
                    .shadow(color: .black.opacity(0.32), radius: 16, y: 6)
            }
        }
    }
}

private struct DuckGlassTintedCapsuleModifier: ViewModifier {
    let tint: Color
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if interactive {
                content.glassEffect(.regular.tint(tint).interactive(), in: .capsule)
            } else {
                content.glassEffect(.regular.tint(tint), in: .capsule)
            }
        } else {
            content.background(reduceTransparency ? tint : tint.opacity(0.92), in: Capsule())
        }
    }
}

extension View {
    func duckGlassCapsule(interactive: Bool = false) -> some View {
        modifier(DuckGlassCapsuleModifier(interactive: interactive))
    }

    func duckGlassTintedCapsule(_ tint: Color, interactive: Bool = true) -> some View {
        modifier(DuckGlassTintedCapsuleModifier(tint: tint, interactive: interactive))
    }

    func duckGlassPanel(cornerRadius: CGFloat = 18) -> some View {
        modifier(DuckGlassPanelModifier(cornerRadius: cornerRadius))
    }
}
