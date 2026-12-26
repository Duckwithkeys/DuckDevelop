//
//  DuckGlassStyle.swift
//  DuckDevelop
//
//  Matches DuckSort's macOS 27 Liquid Glass design language with native
//  `.glassEffect(...)` and Reduce Transparency / Increase Contrast fallbacks.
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
        if reduceTransparency {
            let strokeOpacity: Double = colorSchemeContrast == .increased ? 0.85 : 0.52
            let strokeWidth: CGFloat = colorSchemeContrast == .increased ? 1.25 : 0.75
            content
                .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor).opacity(strokeOpacity), lineWidth: strokeWidth))
        } else if interactive {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.glassEffect(.regular, in: .capsule)
        }
    }
}

private struct DuckGlassPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    func body(content: Content) -> some View {
        if reduceTransparency {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let strokeOpacity: Double = colorSchemeContrast == .increased ? 0.85 : 0.48
            let strokeWidth: CGFloat = colorSchemeContrast == .increased ? 1.25 : 0.75
            content
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor).opacity(strokeOpacity), lineWidth: strokeWidth))
                .shadow(color: .black.opacity(0.32), radius: 16, y: 6)
        } else {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        }
    }
}

private struct DuckGlassTintedCapsuleModifier: ViewModifier {
    let tint: Color
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(tint, in: Capsule())
        } else if interactive {
            content.glassEffect(.regular.tint(tint).interactive(), in: .capsule)
        } else {
            content.glassEffect(.regular.tint(tint), in: .capsule)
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

    func duckCanvasCursor(_ cursor: NSCursor?) -> some View {
        background(DuckCursorTrackerView(cursor: cursor))
    }
}

/// Unified floating Liquid Glass HUD banner for all interactive canvas tools
/// (Eyedroppers, Targeted Adjustment Tools, SAM Object Select, Guided Perspective, Depth Range, and AI Progress).
struct CanvasToolHUD<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10) {
            content()
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .duckGlassCapsule()
        .shadow(color: .black.opacity(0.26), radius: 10, y: 3)
        .padding(.top, 14)
    }
}

/// Lightweight AppKit tracking-rect cursor adapter so canvas tools display native
/// `.openHand`, `.closedHand`, or `.crosshair` cursors without leaking `NSCursor.push()` state.
private struct DuckCursorTrackerView: NSViewRepresentable {
    let cursor: NSCursor?

    func makeNSView(context: Context) -> CursorHostNSView {
        let v = CursorHostNSView()
        v.activeCursor = cursor
        return v
    }

    func updateNSView(_ nsView: CursorHostNSView, context: Context) {
        if nsView.activeCursor !== cursor {
            nsView.activeCursor = cursor
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }

    final class CursorHostNSView: NSView {
        var activeCursor: NSCursor?

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            if let activeCursor {
                addCursorRect(bounds, cursor: activeCursor)
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            window?.invalidateCursorRects(for: self)
        }
    }
}
