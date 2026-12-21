//
//  MergeSheetsView.swift
//  DuckDevelop
//
//  Clean Liquid Glass sheets for Merge to HDR and Merge to Panorama,
//  powered by RAWmakase's rawmakase-hdr-merge & rawmakase-pano crates.
//

import SwiftUI

struct MergeSheetView: View {
    @ObservedObject var model: DuckDevelopModel
    @Environment(\.dismiss) private var dismiss

    @State private var align = true
    @State private var deghost: UInt8 = 0       // 0=None, 1=Low, 2=Medium, 3=High
    @State private var projection: UInt8 = 0    // 0=Auto, 1=Spherical, 2=Cylindrical, 3=Perspective
    @State private var hdrPano = false

    private var rawCount: Int {
        model.filmstrip.compactMap(\.source.rawURL).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: model.mergeMode == 0 ? "camera.filters" : "pano")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(model.mergeMode == 0 ? "Merge to HDR" : "Merge to Panorama")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(rawCount) RAWs")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            if rawCount < 2 {
                Text("Open a folder or select at least 2 RAW photos in the filmstrip to merge.")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }

            if model.mergeMode == 0 {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Auto Align", isOn: $align)
                        .font(.system(size: 12))
                    HStack {
                        Text("Deghost")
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
                .padding(14)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                .padding(14)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if model.isMerging {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Merging into linear floating-point DNG…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            Divider().opacity(0.25)

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.isMerging)
                Spacer()
                Button(model.mergeMode == 0 ? "Merge HDR" : "Stitch Panorama") {
                    if model.mergeMode == 0 {
                        model.runHDRMerge(align: align, deghost: deghost)
                    } else {
                        model.runPanoramaMerge(projection: projection, hdr: hdrPano)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(rawCount < 2 || model.isMerging)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
