//
//  DuckGlassStyle.swift
//  DuckDevelop
//
//  Matches DuckSort's macOS 27 Liquid Glass design language with native
//  `.glassEffect(...)` and Reduce Transparency / Increase Contrast fallbacks.
//

import SwiftUI

enum DuckTheme {
    /// True color-neutral darkroom surfaces (eliminates multi-gray seams and color-vision bias)
    static let windowBackgroundNS = NSColor(srgbRed: 0.094, green: 0.094, blue: 0.102, alpha: 1.0) // #18181A
    static let canvasBackground = Color(red: 0.094, green: 0.094, blue: 0.102)                     // #18181A
    static let inspectorBackground = Color(red: 0.122, green: 0.122, blue: 0.133)                  // #1F1F22
    static let cardFill = Color.white.opacity(0.038)
    static let cardStroke = Color.white.opacity(0.065)
    static let subtleControlFill = Color.white.opacity(0.07)
    static let sliderTrackFill = Color.white.opacity(0.13)
    static let sliderActiveFill = Color.white.opacity(0.68)
    static let sliderHoverFill = Color.white.opacity(0.90)

    static let editedBadgeFill = Color(red: 1.0, green: 0.72, blue: 0.22)     // #FFB838 — black glyph (12.17:1)
    static let rawBadgeFill = Color(red: 0.0, green: 0.376, blue: 0.875)      // #0060DF — white text (~5.6:1)
    static let renderedBadgeFill = Color(red: 0.106, green: 0.490, blue: 0.216) // #1B7D37 — white text (~5.2:1)
}

/// Configures the hosting NSWindow to match DuckSort's seamless unified chrome
/// (`titlebarAppearsTransparent = true`, `.fullSizeContentView`, and matching darkroom background)
/// so there is zero hard horizontal seam between the toolbar, canvas, and inspector.
struct DarkroomWindowConfigurator: NSViewRepresentable {
    var onAttach: ((NSWindow) -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configureIfNeeded(view.window, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let win = nsView.window, context.coordinator.configuredWindow !== win else { return }
        DispatchQueue.main.async {
            configureIfNeeded(win, coordinator: context.coordinator)
        }
    }

    private func configureIfNeeded(_ window: NSWindow?, coordinator: Coordinator) {
        guard let window, coordinator.configuredWindow !== window else { return }
        coordinator.configuredWindow = window
        if !window.titlebarAppearsTransparent {
            window.titlebarAppearsTransparent = true
        }
        if window.titleVisibility != .hidden {
            window.titleVisibility = .hidden
        }
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
        if window.isMovableByWindowBackground {
            window.isMovableByWindowBackground = false
        }
        let minContent = NSSize(width: 1260, height: 740)
        window.contentMinSize = minContent
        let currentContent = window.contentLayoutRect.size
        if currentContent.width < minContent.width || currentContent.height < minContent.height {
            window.setContentSize(NSSize(
                width: max(currentContent.width, minContent.width),
                height: max(currentContent.height, minContent.height)
            ))
        }
        window.backgroundColor = DuckTheme.windowBackgroundNS
        onAttach?(window)
    }

    final class Coordinator {
        weak var configuredWindow: NSWindow?
    }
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
