//
//  DuckGlassStyle.swift
//  DuckDevelop
//
//  Matches DuckSort's macOS 26 Liquid Glass design language with native
//  `.glassEffect(...)` on macOS 26+ and translucent material + specular
//  hairline rim fallback on macOS 15.
//

import SwiftUI

extension View {
    @ViewBuilder
    func duckGlassCapsule(interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if interactive {
                self.glassEffect(.regular.interactive(), in: .capsule)
            } else {
                self.glassEffect(.regular, in: .capsule)
            }
        } else {
            self
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
        }
    }

    @ViewBuilder
    func duckGlassPanel(cornerRadius: CGFloat = 18) -> some View {
        if #available(macOS 26.0, *) {
            self
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        } else {
            self
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.32), radius: 16, y: 6)
        }
    }
}
