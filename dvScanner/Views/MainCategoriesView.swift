import SwiftUI

struct MainCategoriesView: View {
    let data: BrowserData
    @Binding var selectedID: String?

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selectedID) {
                Section("Data Categories") {
                    HStack(spacing: 8) {
                        Image(systemName: "internaldrive")
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text("All Files")
                            .fontWeight(.medium)
                        Spacer()
                        Text(Formatters.formatBytes(data.totalBytes))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .tag(ScannerViewModel.allFilesID)

                    ForEach(data.mainItems) { item in
                        CategoryRow(item: item, totalBytes: data.totalBytes)
                            .contentShape(Rectangle())
                            .tag(item.id)
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Total Space Analysed: \(Formatters.formatBytes(data.totalBytes))")
                    Text("Total Files: \(Formatters.formatCountShort(data.totalFiles))")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}

private struct CategoryRow: View {
    let item: MainCategoryItem
    let totalBytes: UInt64

    private var ratio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, Double(item.size) / Double(totalBytes))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if item.isSubLabel {
                    Text("- \(item.displayTitle)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(item.displayTitle)
                        .fontWeight(.medium)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Spacer()
                Text(Formatters.formatBytes(item.size))
                    .font(.callout.monospacedDigit())
                    .fontWeight(item.isSubLabel ? .regular : .semibold)
            }

            HStack(spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(.quaternary)
                        Capsule()
                            .fill(item.isSubLabel ? Color.secondary.opacity(0.6) : Color.green)
                            .frame(width: max(2, geo.size.width * ratio))
                    }
                }
                .frame(height: 5)

                Text(String(format: "%4.1f%%", ratio * 100))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)

                Text(Formatters.formatCountShort(item.count))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.orange)
                    .frame(width: 42, alignment: .trailing)
            }
        }
        .padding(.leading, item.isSubLabel ? 14 : 0)
        .padding(.vertical, 2)
    }
}
