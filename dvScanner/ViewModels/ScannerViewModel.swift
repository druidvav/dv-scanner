import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class ScannerViewModel {
    enum Phase: Equatable {
        case idle
        case scanning(targetPath: String, isRescan: Bool)
        case browsing
        case error(String)
    }

    var rootPath: String = "/"
    var phase: Phase = .idle
    var statusMessage: String? = nil
    var cacheSizeBytes: UInt64 = ScanCache.cacheSizeBytes()
    var hasFullDiskAccess: Bool = ScannerViewModel.checkFullDiskAccess()

    // Progress state
    var stats = ScanStats()
    var totalEstimate: UInt64 = 0
    var elapsedSeconds: TimeInterval = 0

    static let allFilesID = "__ALL__"

    // Browser state
    var entries: [ScanEntry] = []
    var browserData: BrowserData? = nil
    var selectedSidebarID: String? = ScannerViewModel.allFilesID {
        didSet {
            guard selectedSidebarID != oldValue else { return }
            applySidebarSelection()
        }
    }
    var selectedCategory: String? = nil
    var selectedSubLabel: String? = nil
    var dirStack: [String] = []
    var currentListing: [DirItem] = []
    var selectedDirItemID: String? = nil

    private func applySidebarSelection() {
        if let id = selectedSidebarID,
           id != Self.allFilesID,
           let item = browserData?.mainItems.first(where: { $0.id == id }) {
            selectedCategory = item.category
            selectedSubLabel = item.subLabel
        } else {
            selectedCategory = nil
            selectedSubLabel = nil
        }
        if let data = browserData {
            dirStack = [data.root]
            refreshListing()
        }
    }

    private var cancelledFlag = AtomicFlag()
    private var activeScanID: UUID? = nil
    private let scanQueue = DispatchQueue(label: "com.druidvav.dvScanner.scan", qos: .userInitiated)
    private var timer: Timer?

    var isScanning: Bool {
        if case .scanning = phase { return true }
        return false
    }

    func refreshCacheSize() {
        cacheSizeBytes = ScanCache.cacheSizeBytes()
    }

    func refreshFullDiskAccess() {
        hasFullDiskAccess = Self.checkFullDiskAccess()
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func checkFullDiskAccess() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let probePaths = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            "\(home)/Library/Safari/Bookmarks.plist",
            "\(home)/Library/Mail",
            "\(home)/Library/Messages",
        ]
        var sawExistingProbe = false
        for path in probePaths {
            var st = stat()
            if lstat(path, &st) == 0 {
                sawExistingProbe = true
                if (st.st_mode & S_IFMT) == S_IFDIR {
                    if let dp = opendir(path) {
                        closedir(dp)
                        return true
                    }
                } else {
                    let fd = open(path, O_RDONLY)
                    if fd >= 0 {
                        close(fd)
                        return true
                    }
                }
            }
        }
        return !sawExistingProbe
    }

    var currentDir: String {
        dirStack.last ?? rootPath
    }

    var filterLabel: String {
        if let cat = selectedCategory, let sub = selectedSubLabel {
            return "\(cat) / \(sub)"
        } else if let cat = selectedCategory {
            return cat
        } else {
            return "All"
        }
    }

    var progressRatio: Double {
        guard totalEstimate > 0 else { return 0 }
        return min(1.0, Double(stats.bytesFound) / Double(totalEstimate))
    }

    var etaString: String {
        if stats.done {
            return "done"
        }
        let ratio = progressRatio
        guard ratio > 0.02, elapsedSeconds > 0 else { return "…" }
        let totalSecs = elapsedSeconds / ratio
        let remaining = UInt64(max(0.0, totalSecs - elapsedSeconds))
        return "est. \(remaining)s"
    }

    var elapsedString: String {
        let secs = Int(elapsedSeconds)
        return String(format: "%02d:%02d", secs / 60, secs % 60)
    }

    func chooseFolder() {
        guard !isScanning else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Select Folder"
        panel.directoryURL = URL(fileURLWithPath: rootPath)
        if panel.runModal() == .OK, let url = panel.url {
            rootPath = PathUtils.canonicalize(url.path)
            startScan(noCache: false, cacheOnly: false)
        }
    }

    func startScan(noCache: Bool = false, cacheOnly: Bool = false) {
        guard !isScanning else { return }
        let canonicalRoot = PathUtils.canonicalize(rootPath)
        rootPath = canonicalRoot
        statusMessage = nil

        if !noCache {
            if let cache = try? ScanCache.open(),
               let cached = cache.load(root: canonicalRoot) {
                statusMessage = "Loaded \(Formatters.formatCount(UInt64(cached.count))) entries from cache."
                let built = BrowserData.build(root: canonicalRoot, entries: cached)
                applyScanResult(root: canonicalRoot, entries: cached, data: built)
                refreshCacheSize()
                return
            }
        }

        if cacheOnly {
            statusMessage = "No cached scan found for \(canonicalRoot)."
            if browserData == nil {
                phase = .idle
            }
            refreshCacheSize()
            return
        }

        beginBackgroundScan(targetPath: canonicalRoot, isRescan: false)
    }

    func rescanCurrentDirectory() {
        guard !isScanning, case .browsing = phase else { return }
        let target = currentDir
        beginBackgroundScan(targetPath: target, isRescan: true)
    }

    func cancelScan() {
        cancelledFlag.set()
        activeScanID = nil
        stopTimer()
        if browserData != nil {
            phase = .browsing
            statusMessage = "Scan cancelled."
        } else {
            phase = .idle
            statusMessage = "Scan cancelled."
        }
    }

    private func beginBackgroundScan(targetPath: String, isRescan: Bool) {
        guard !isScanning else { return }
        let scanID = UUID()
        activeScanID = scanID
        cancelledFlag = AtomicFlag()
        let flag = cancelledFlag
        stats = ScanStats()
        totalEstimate = Formatters.estimateTotal(path: targetPath)
        elapsedSeconds = 0
        phase = .scanning(targetPath: targetPath, isRescan: isRescan)

        let startTime = Date()
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeScanID == scanID else { return }
                let newElapsed = Date().timeIntervalSince(startTime)
                if Int(newElapsed) != Int(self.elapsedSeconds) {
                    self.elapsedSeconds = newElapsed
                }
            }
        }

        let currentRoot = self.rootPath
        let existingEntriesSnapshot = isRescan ? self.entries : []

        scanQueue.async { [weak self] in
            let scanner = DiskScanner(root: targetPath)
            do {
                let resultEntries = try scanner.run(
                    isCancelled: { flag.isSet() },
                    onStats: { newStats in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeScanID == scanID else { return }
                            self.stats = newStats
                        }
                    }
                )

                let wasCancelled = flag.isSet()
                if wasCancelled {
                    Task { @MainActor [weak self] in
                        self?.refreshCacheSize()
                    }
                    return
                }

                let reportStage: @Sendable (String, String) -> Void = { stage, detail in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeScanID == scanID else { return }
                        self.stats.done = false
                        self.stats.stage = stage
                        self.stats.currentPath = detail
                    }
                }

                if isRescan {
                    reportStage("Building tree", "Merging rescanned entries…")
                    var updated = existingEntriesSnapshot.filter { !PathUtils.startsWith($0.path, prefix: targetPath) }
                    updated.append(contentsOf: resultEntries)
                    let built = BrowserData.build(root: currentRoot, entries: updated) { doneCount, totalCount in
                        reportStage("Building tree", "Aggregating \(Formatters.formatCount(UInt64(doneCount))) / \(Formatters.formatCount(UInt64(totalCount))) items…")
                    }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.refreshCacheSize()
                        guard self.activeScanID == scanID else { return }
                        self.activeScanID = nil
                        self.stopTimer()
                        self.applyScanResult(root: currentRoot, entries: updated, data: built, preserveDir: targetPath)
                        self.statusMessage = "Rescanned \(targetPath)."
                    }
                } else {
                    let built = BrowserData.build(root: targetPath, entries: resultEntries) { doneCount, totalCount in
                        reportStage("Building tree", "Aggregating \(Formatters.formatCount(UInt64(doneCount))) / \(Formatters.formatCount(UInt64(totalCount))) items…")
                    }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        guard self.activeScanID == scanID else { return }
                        self.activeScanID = nil
                        self.stopTimer()
                        self.applyScanResult(root: targetPath, entries: resultEntries, data: built)
                        self.statusMessage = "Saving cache…"
                    }
                    if let cache = try? ScanCache.open() {
                        try? cache.save(root: targetPath, entries: resultEntries)
                        cache.optimize()
                    }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.refreshCacheSize()
                        if self.statusMessage == "Saving cache…" {
                            self.statusMessage = nil
                        }
                    }
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.activeScanID == scanID else { return }
                    self.activeScanID = nil
                    self.stopTimer()
                    self.phase = .error(error.localizedDescription)
                }
            }
        }
    }

    private func applyScanResult(root: String, entries: [ScanEntry], data: BrowserData, preserveDir: String? = nil) {
        self.entries = entries
        self.browserData = data
        if let preserveDir, PathUtils.startsWith(preserveDir, prefix: root) {
            // Keep existing selection & rebuild stack up to preserveDir
            self.dirStack = Self.buildDirStack(from: root, to: preserveDir)
        } else {
            let firstID = data.mainItems.first?.id ?? Self.allFilesID
            self.selectedSidebarID = firstID
            if let item = data.mainItems.first {
                self.selectedCategory = item.category
                self.selectedSubLabel = item.subLabel
            } else {
                self.selectedCategory = nil
                self.selectedSubLabel = nil
            }
            self.dirStack = [root]
        }
        self.refreshListing()
        self.phase = .browsing
    }

    private static func buildDirStack(from root: String, to target: String) -> [String] {
        if root == target { return [root] }
        var stack: [String] = []
        var cur = target
        while !cur.isEmpty {
            stack.append(cur)
            if cur == root || cur == "/" { break }
            let parent = (cur as NSString).deletingLastPathComponent
            if parent == cur { break }
            cur = parent
        }
        return stack.reversed()
    }

    func refreshListing() {
        guard let data = browserData else {
            currentListing = []
            return
        }
        currentListing = data.listDir(
            dir: currentDir,
            category: selectedCategory,
            subLabel: selectedSubLabel
        )
        selectedDirItemID = currentListing.first?.id
    }

    func descend(into item: DirItem) {
        guard case .dir(let path, _, _, _) = item else { return }
        dirStack.append(path)
        refreshListing()
    }

    func ascend() {
        guard dirStack.count > 1 else {
            selectedSidebarID = Self.allFilesID
            return
        }
        dirStack.removeLast()
        refreshListing()
    }

    func navigateToBreadcrumb(_ path: String) {
        guard let idx = dirStack.firstIndex(of: path) else { return }
        dirStack = Array(dirStack.prefix(idx + 1))
        refreshListing()
    }

    func openInFinder(path: String? = nil) {
        let target = path ?? currentDir
        let url = URL(fileURLWithPath: target)
        if path != nil {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func exportJSON() {
        guard let data = browserData else { return }
        let json = data.jsonSummary(entries: entries)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "scan-summary.json"
        if panel.runModal() == .OK, let url = panel.url {
            try? json.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

private final class AtomicFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    func isSet() -> Bool {
        lock.lock()
        let v = value
        lock.unlock()
        return v
    }
}
