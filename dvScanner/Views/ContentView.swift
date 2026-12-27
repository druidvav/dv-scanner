import SwiftUI

struct ContentView: View {
    @State private var vm = ScannerViewModel()

    var body: some View {
        Group {
            switch vm.phase {
            case .idle:
                WelcomeView(vm: vm)
            case .scanning(let targetPath, _):
                ScanProgressView(
                    targetPath: targetPath,
                    stats: vm.stats,
                    progressRatio: vm.progressRatio,
                    elapsedString: vm.elapsedString,
                    etaString: vm.etaString,
                    onCancel: { vm.cancelScan() }
                )
            case .browsing:
                if let data = vm.browserData {
                    VStack(spacing: 0) {
                        if !vm.hasFullDiskAccess {
                            FullDiskAccessBanner(onOpenSettings: { vm.openFullDiskAccessSettings() })
                            Divider()
                        }
                        NavigationSplitView {
                            MainCategoriesView(data: data, selectedID: $vm.selectedSidebarID)
                                .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 380)
                        } detail: {
                            DirBrowserView(vm: vm, data: data)
                        }
                    }
                }
            case .error(let message):
                ContentUnavailableView {
                    Label("Scan Failed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") {
                        vm.startScan(noCache: true)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if let status = vm.statusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Button {
                    vm.startScan(noCache: false)
                } label: {
                    Label("Scan", systemImage: "magnifyingglass")
                }
                .disabled(vm.isScanning)
                .help("Scan (uses 5-minute cache if valid)")

                Button {
                    vm.startScan(noCache: true)
                } label: {
                    Label("Fresh Scan", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(vm.isScanning)
                .help("Ignore cache and run a fresh scan")

                Button {
                    vm.startScan(noCache: false, cacheOnly: true)
                } label: {
                    Label("Cache Only", systemImage: "tray.full")
                }
                .disabled(vm.isScanning)
                .help("Load cached results without scanning")

                if vm.browserData != nil {
                    Button {
                        vm.exportJSON()
                    } label: {
                        Label("Export JSON", systemImage: "square.and.arrow.up")
                    }
                    .disabled(vm.isScanning)
                    .help("Export category summary as JSON")
                }
            }

            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 5) {
                    Image(systemName: "internaldrive")
                    Text("Cache: \(Formatters.formatBytes(vm.cacheSizeBytes))")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .padding(.horizontal, 6)
                .help("Disk space used by the SQLite cache")
            }
        }
        .onAppear {
            vm.refreshCacheSize()
            vm.refreshFullDiskAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.refreshFullDiskAccess()
        }
        .frame(minWidth: 880, minHeight: 540)
    }
}

private struct FullDiskAccessBanner: View {
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.orange)
            Text("Full Disk Access is not granted — protected folders (Mail, Messages, Safari, Containers) are skipped.")
                .font(.callout)
            Spacer()
            Button("Open Settings…", action: onOpenSettings)
                .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }
}

private struct WelcomeView: View {
    @Bindable var vm: ScannerViewModel

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "internaldrive")
                .font(.system(size: 52))
                .foregroundStyle(.cyan)

            Text("dvScanner")
                .font(.largeTitle)
                .fontWeight(.semibold)

            Text("Target: \(vm.rootPath)")
                .font(.callout)
                .foregroundStyle(.secondary)

            if let status = vm.statusMessage {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if !vm.hasFullDiskAccess {
                FullDiskAccessBanner(onOpenSettings: { vm.openFullDiskAccessSettings() })
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: 620)
            }

            HStack(spacing: 12) {
                Button("Choose Folder…") {
                    vm.chooseFolder()
                }
                Button("Scan \(vm.rootPath == "/" ? "/" : (vm.rootPath as NSString).lastPathComponent)") {
                    vm.startScan(noCache: false)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
