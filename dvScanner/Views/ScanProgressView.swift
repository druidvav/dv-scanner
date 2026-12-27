import SwiftUI

struct ScanProgressView: View {
    let targetPath: String
    let stats: ScanStats
    let progressRatio: Double
    let elapsedString: String
    let etaString: String
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                if stats.done {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.title2)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(stats.done ? "Done" : stats.stage)
                    .font(.headline)
                Text(targetPath)
                    .font(.headline)
                    .foregroundStyle(.cyan)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }

            HStack(spacing: 6) {
                Text("Current:")
                    .foregroundStyle(.secondary)
                Text(Formatters.truncatePath(stats.currentPath, maxLen: 80))
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.yellow)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Grid(alignment: .leading, horizontalSpacing: 40, verticalSpacing: 8) {
                GridRow {
                    LabeledValue(label: "Files scanned:", value: Formatters.formatCount(stats.filesScanned))
                    LabeledValue(label: "Size found:", value: Formatters.formatBytes(stats.bytesFound))
                }
                GridRow {
                    LabeledValue(label: "Directories:", value: Formatters.formatCount(stats.dirsScanned))
                    LabeledValue(label: "Elapsed:", value: elapsedString)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: stats.done ? 1.0 : progressRatio)
                    .progressViewStyle(.linear)
                    .tint(.green)

                HStack {
                    let pct = Int((stats.done ? 1.0 : progressRatio) * 100)
                    Text("\(pct)%  \(etaString)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    if !stats.done {
                        Button("Cancel", role: .cancel, action: onCancel)
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 640)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.separator, lineWidth: 1)
        )
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct LabeledValue: View {
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .font(.callout)
    }
}
