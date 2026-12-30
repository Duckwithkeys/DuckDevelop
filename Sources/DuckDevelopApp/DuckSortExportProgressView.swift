//
//  DuckSortExportProgressView.swift
//  DuckDevelop
//
//  Isolated `@Observable` Liquid Glass UI for live DuckSort `--export-job` progress:
//  - Prominent hero card on DuckDevelop's starting screen (`DuckSortExportCardHostView`)
//  - Persistent compact banner when a photo is open (`DuckSortExportBannerHostView`)
//

import DuckDevelopCore
import SwiftUI

/// Prominent live DuckSort export card displayed on DuckDevelop's starting screen.
struct DuckSortExportCardHostView: View {
    var model: DuckDevelopModel

    var body: some View {
        if let status = model.duckSortExportStatus {
            cardContent(for: status)
                .frame(maxWidth: 460)
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .duckGlassPanel(cornerRadius: 16)
                .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
    }

    @ViewBuilder
    private func cardContent(for status: DuckSortExportStatus) -> some View {
        switch status.state {
        case .running:
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let elapsed = status.elapsedSeconds(now: context.date)
                let eta = status.estimatedRemainingSeconds(now: context.date)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Exporting from DuckSort…")
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Button(role: .destructive) {
                            model.cancelDuckSortExport()
                        } label: {
                            Text(model.isCancellingDuckSortExport ? "Cancelling…" : "Cancel")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isCancellingDuckSortExport)
                        .accessibilityLabel("Cancel DuckSort export")
                    }

                    ProgressView(value: status.progressFraction)
                        .progressViewStyle(.linear)
                        .tint(.accentColor)

                    HStack(spacing: 8) {
                        Text("\(status.completed) / \(status.total) \(status.total == 1 ? "photo" : "photos") (\(status.progressPercent)%)")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        Spacer()
                        if status.failedCount > 0 {
                            Text("\(status.failedCount) failed")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                    }

                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "photo")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                            Text(status.currentFilename.isEmpty ? "Preparing…" : status.currentFilename)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        timingLabel(elapsed: elapsed, eta: eta)
                    }
                }
            }

        case .completed:
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export complete (\(status.completed) / \(status.total))")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Finished in \(DuckSortExportStatus.formatDuration(status.elapsedSeconds()))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Dismiss") {
                    model.dismissDuckSortExportStatus()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .cancelled:
            HStack(spacing: 12) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export cancelled (\(status.completed) / \(status.total))")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Stopped after \(DuckSortExportStatus.formatDuration(status.elapsedSeconds()))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Dismiss") {
                    model.dismissDuckSortExportStatus()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .failed:
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(
                        status.total > 0
                            ? "Export finished with \(status.failedCount) error\(status.failedCount == 1 ? "" : "s") (\(status.completed) / \(status.total))"
                            : "DuckSort export failed"
                    )
                    .font(.system(size: 13.5, weight: .semibold))
                    if let err = status.errorMessage, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Button("Dismiss") {
                    model.dismissDuckSortExportStatus()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func timingLabel(elapsed: TimeInterval, eta: TimeInterval?) -> some View {
        let elapsedText = DuckSortExportStatus.formatDuration(elapsed)
        let summary: String
        if let eta {
            summary = "Elapsed \(elapsedText) · ~\(DuckSortExportStatus.formatDuration(eta)) left"
        } else {
            summary = "Elapsed \(elapsedText) · Estimating…"
        }
        return Text(summary)
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
    }
}

/// Persistent compact live DuckSort export banner shown at the top of the canvas when a photo is open.
struct DuckSortExportBannerHostView: View {
    var model: DuckDevelopModel

    var body: some View {
        if model.pairedSource != nil, let status = model.duckSortExportStatus {
            bannerContent(for: status)
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .duckGlassCapsule()
                .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
        }
    }

    @ViewBuilder
    private func bannerContent(for status: DuckSortExportStatus) -> some View {
        switch status.state {
        case .running:
            TimelineView(.periodic(from: .now, by: 1.0)) { context in
                let elapsed = status.elapsedSeconds(now: context.date)
                let eta = status.estimatedRemainingSeconds(now: context.date)

                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Exporting from DuckSort…")
                        .font(.system(size: 12, weight: .semibold))
                    ProgressView(value: status.progressFraction)
                        .progressViewStyle(.linear)
                        .frame(width: 84)
                        .tint(.accentColor)
                    Text("\(status.completed) / \(status.total) (\(status.progressPercent)%)")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    if !status.currentFilename.isEmpty {
                        Text(status.currentFilename)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 140)
                    }
                    Text(
                        eta.map { "\(DuckSortExportStatus.formatDuration(elapsed)) · ~\(DuckSortExportStatus.formatDuration($0)) left" }
                            ?? DuckSortExportStatus.formatDuration(elapsed)
                    )
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    Button(role: .destructive) {
                        model.cancelDuckSortExport()
                    } label: {
                        Text(model.isCancellingDuckSortExport ? "Cancelling…" : "Cancel")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(model.isCancellingDuckSortExport)
                }
            }

        case .completed:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.green)
                Text("Export complete (\(status.completed) / \(status.total))")
                    .font(.system(size: 12, weight: .semibold))
                dismissIconButton
            }

        case .cancelled:
            HStack(spacing: 8) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("Export cancelled (\(status.completed) / \(status.total))")
                    .font(.system(size: 12, weight: .semibold))
                dismissIconButton
            }

        case .failed:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(
                    status.total > 0
                        ? "Export finished with \(status.failedCount) error\(status.failedCount == 1 ? "" : "s")"
                        : "DuckSort export failed"
                )
                .font(.system(size: 12, weight: .semibold))
                dismissIconButton
            }
        }
    }

    private var dismissIconButton: some View {
        Button {
            model.dismissDuckSortExportStatus()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Dismiss export status")
    }
}
