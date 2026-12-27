import SwiftUI

struct DirBrowserView: View {
    @Bindable var vm: ScannerViewModel
    let data: BrowserData

    var body: some View {
        let dirTotal = data.dirTotal(
            dir: vm.currentDir,
            category: vm.selectedCategory,
            subLabel: vm.selectedSubLabel
        )

        VStack(spacing: 0) {
            // Header / Breadcrumb bar
            HStack(spacing: 8) {
                Button {
                    vm.ascend()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(vm.dirStack.count <= 1)
                .help("Go up one level")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(vm.dirStack.enumerated()), id: \.offset) { idx, path in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            let label = path == "/" ? "/" : (path as NSString).lastPathComponent
                            Button(label) {
                                vm.navigateToBreadcrumb(path)
                            }
                            .buttonStyle(.plain)
                            .font(.callout)
                            .fontWeight(idx == vm.dirStack.count - 1 ? .semibold : .regular)
                            .foregroundStyle(idx == vm.dirStack.count - 1 ? .cyan : .secondary)
                        }
                    }
                }

                Text("[\(vm.filterLabel)]")
                    .font(.caption)
                    .fontWeight(.medium)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.yellow.opacity(0.18), in: Capsule())
                    .foregroundStyle(.yellow)

                Spacer()

                Button {
                    vm.openInFinder()
                } label: {
                    Label("Finder", systemImage: "folder")
                }
                .help("Open current directory in Finder")

                Button {
                    vm.rescanCurrentDirectory()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                }
                .help("Rescan current directory")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            // Directory contents
            if vm.currentListing.isEmpty {
                ContentUnavailableView(
                    "No matching items",
                    systemImage: "folder",
                    description: Text("No items in \(vm.currentDir) for filter [\(vm.filterLabel)].")
                )
            } else {
                List(vm.currentListing, selection: $vm.selectedDirItemID) { item in
                    DirItemRow(item: item, dirTotalBytes: dirTotal.size)
                        .tag(item.id)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            if item.isDir {
                                vm.descend(into: item)
                            } else {
                                vm.openInFinder(path: item.path)
                            }
                        }
                        .contextMenu {
                            if item.isDir {
                                Button("Open") {
                                    vm.descend(into: item)
                                }
                            }
                            Button("Reveal in Finder") {
                                vm.openInFinder(path: item.path)
                            }
                        }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
                .onKeyPress(.return) {
                    if let id = vm.selectedDirItemID,
                       let item = vm.currentListing.first(where: { $0.id == id }),
                       item.isDir {
                        vm.descend(into: item)
                        return .handled
                    }
                    return .ignored
                }
                .onKeyPress(.rightArrow) {
                    if let id = vm.selectedDirItemID,
                       let item = vm.currentListing.first(where: { $0.id == id }),
                       item.isDir {
                        vm.descend(into: item)
                        return .handled
                    }
                    return .ignored
                }
                .onKeyPress(.leftArrow) {
                    if vm.dirStack.count > 1 {
                        vm.ascend()
                        return .handled
                    }
                    return .ignored
                }
            }

            Divider()

            // Footer
            HStack(spacing: 16) {
                Text("\(vm.currentListing.count) items in view")
                Text("total size: \(Formatters.formatBytes(dirTotal.size))")
                Text("total files: \(Formatters.formatCountShort(dirTotal.count))")
                Spacer()
                Text(vm.currentDir)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
        }
    }
}

private struct DirItemRow: View {
    let item: DirItem
    let dirTotalBytes: UInt64

    private var ratio: Double {
        guard dirTotalBytes > 0 else { return 0 }
        return min(1.0, Double(item.size) / Double(dirTotalBytes))
    }

    var body: some View {
        HStack(spacing: 10) {
            iconView
                .frame(width: 18)

            Text(Formatters.formatBytes(item.size))
                .font(.callout.monospacedDigit())
                .fontWeight(.semibold)
                .frame(width: 82, alignment: .trailing)

            Text(Formatters.formatCountShort(item.count))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.orange)
                .frame(width: 50, alignment: .trailing)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.quaternary)
                    Capsule()
                        .fill(Color.green)
                        .frame(width: max(2, geo.size.width * ratio))
                }
            }
            .frame(width: 90, height: 6)

            Text(String(format: "%5.1f%%", ratio * 100))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)

            Text(item.isDir ? "\(item.name)/" : item.name)
                .foregroundStyle(nameColor)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            if item.isDir {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var iconView: some View {
        switch item {
        case .dir:
            Image(systemName: "folder.fill")
                .foregroundStyle(.cyan)
        case .opaqueDir:
            Image(systemName: "shippingbox.fill")
                .foregroundStyle(.yellow)
        case .file:
            Image(systemName: "doc")
                .foregroundStyle(.secondary)
        }
    }

    private var nameColor: Color {
        switch item {
        case .dir: return .cyan
        case .opaqueDir: return .yellow
        case .file: return .primary
        }
    }
}
