//
//  MergeSheetsView.swift
//  DuckDevelop
//
//  Clean Liquid Glass sheets for Merge to HDR and Merge to Panorama,
//  with per-frame selection checklist and live stage progress.
//

import SwiftUI

struct MergeSheetView: View {
    var model: DuckDevelopModel
    @Environment(\.dismiss) private var dismiss

    @State private var align = true
    @State private var deghost: UInt8 = 0       // 0=None, 1=Low, 2=Medium, 3=High
    @State private var projection: UInt8 = 0    // 0=Auto, 1=Spherical, 2=Cylindrical, 3=Perspective
    @State private var hdrPano = false
    @State private var selectedPaths: Set<String> = []

    private var rawItems: [FilmstripItem] {
        model.filmstrip.filter { $0.source.rawURL != nil }
    }

    private var selectedURLs: [URL] {
        rawItems.compactMap { item in
            guard let url = item.source.rawURL, selectedPaths.contains(url.path) else { return nil }
            return url
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(DuckTheme.rawBadgeFill.opacity(0.20))
                        .frame(width: 34, height: 34)
                    Image(systemName: model.mergeMode == 0 ? "camera.filters" : "pano")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.mergeMode == 0 ? "Merge to HDR" : "Merge to Panorama")
                        .font(.system(size: 15, weight: .semibold))
                    Text(model.mergeMode == 0
                         ? "Combine bracketed RAW exposures into a 32-bit linear DNG"
                         : "Stitch overlapping RAW frames into a seamless DNG panorama")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(selectedURLs.count) / \(rawItems.count) RAWs")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(DuckTheme.subtleControlFill, in: Capsule())
            }

            if rawItems.count < 2 {
                Text("Open a folder or select at least 2 RAW photos in the filmstrip to merge.")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
                    )
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Frames to Merge")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button("All") {
                            selectedPaths = Set(rawItems.compactMap { $0.source.rawURL?.path })
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        Text("•").foregroundStyle(.secondary.opacity(0.5))
                        Button("None") {
                            selectedPaths.removeAll()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    }

                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(rawItems) { item in
                                if let url = item.source.rawURL {
                                    let isOn = selectedPaths.contains(url.path)
                                    Button {
                                        if isOn { selectedPaths.remove(url.path) }
                                        else { selectedPaths.insert(url.path) }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                                                .font(.system(size: 13))
                                            if let thumb = item.thumbnail {
                                                Image(nsImage: thumb)
                                                    .resizable()
                                                    .aspectRatio(contentMode: .fill)
                                                    .frame(width: 30, height: 22)
                                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                            }
                                            Text(url.lastPathComponent)
                                                .font(.system(size: 11.5, weight: isOn ? .medium : .regular))
                                                .lineLimit(1)
                                            Spacer()
                                            Text("RAW")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(DuckTheme.rawBadgeFill, in: RoundedRectangle(cornerRadius: 3))
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(isOn ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 156)
                }
                .padding(12)
                .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
                )
            }

            if model.mergeMode == 0 {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Auto Align Frames", isOn: $align)
                        .font(.system(size: 12))
                    HStack {
                        Text("Deghosting")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("Deghost", selection: $deghost) {
                            Text("None").tag(UInt8(0))
                            Text("Low").tag(UInt8(1))
                            Text("Medium").tag(UInt8(2))
                            Text("High").tag(UInt8(3))
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 240)
                    }
                }
                .padding(12)
                .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
                )
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Projection")
                            .font(.system(size: 12))
                        Spacer()
                        Picker("Projection", selection: $projection) {
                            Text("Auto").tag(UInt8(0))
                            Text("Spherical").tag(UInt8(1))
                            Text("Cylindrical").tag(UInt8(2))
                            Text("Perspective").tag(UInt8(3))
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 150)
                    }
                    Toggle("HDR Panorama (merge brackets first)", isOn: $hdrPano)
                        .font(.system(size: 12))
                }
                .padding(12)
                .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
                )
            }

            if model.isMerging {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(model.mergeStageText.isEmpty ? "Merging into linear floating-point DNG…" : model.mergeStageText)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((model.mergeProgress * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: model.mergeProgress, total: 1.0)
                        .progressViewStyle(.linear)
                }
                .padding(10)
                .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 0.75)
                .padding(.top, 2)

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isMerging)
                Spacer()
                Button(model.mergeMode == 0 ? "Merge HDR" : "Stitch Panorama") {
                    if model.mergeMode == 0 {
                        model.runHDRMerge(urls: selectedURLs, align: align, deghost: deghost)
                    } else {
                        model.runPanoramaMerge(urls: selectedURLs, projection: projection, hdr: hdrPano)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(DuckTheme.rawBadgeFill)
                .disabled(selectedURLs.count < 2 || model.isMerging)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 468)
        .background(DuckTheme.inspectorBackground)
        .onAppear {
            if selectedPaths.isEmpty {
                selectedPaths = Set(rawItems.prefix(rawItems.count <= 8 ? rawItems.count : 0).compactMap { $0.source.rawURL?.path })
            }
        }
    }
}
