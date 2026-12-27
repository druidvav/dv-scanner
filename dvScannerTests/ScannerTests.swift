import XCTest
@testable import dvScanner

final class ScannerTests: XCTestCase {
    func testPathGlobPrefixMatching() {
        let yaml = """
        rules:
          - category: "Trash"
            path_glob: "/Users/*/.Trash"
        """
        let classifier = Classifier(home: "/Users/test", yamlData: Data(yaml.utf8))
        XCTAssertEqual(classifier.classify(path: "/Users/john/.Trash").0, "Trash")
        XCTAssertEqual(classifier.classify(path: "/Users/john/.Trash/file.txt").0, "Trash")
        XCTAssertEqual(classifier.classify(path: "/Users/john/.Trash/subdir/file.txt").0, "Trash")
    }

    func testPathGlobStrictDepth() {
        let yaml = """
        rules:
          - category: "Apple Development"
            path_glob: "/Users/*/Applications/Xcode.app"
        """
        let classifier = Classifier(home: "/Users/test", yamlData: Data(yaml.utf8))
        XCTAssertNotEqual(
            classifier.classify(path: "/Users/test/Library/Caches/com.apple.python/Applications/XCode.app").0,
            "Apple Development"
        )
        XCTAssertEqual(
            classifier.classify(path: "/Users/test/Applications/Xcode.app").0,
            "Apple Development"
        )
    }

    func testSimulatorRuntimeMatchingFromBundledRules() throws {
        let url = Bundle(for: type(of: self)).url(forResource: "classifier", withExtension: "yml")
            ?? Bundle.main.url(forResource: "classifier", withExtension: "yml")
        let data: Data
        if let url {
            data = try Data(contentsOf: url)
        } else {
            data = Classifier.loadDefaultYAMLData()
        }
        XCTAssertFalse(data.isEmpty, "classifier.yml should be bundled")
        let classifier = Classifier(home: "/Users/test", yamlData: data)
        for runtime in ["iOSSimulatorRuntime", "watchOSSimulatorRuntime"] {
            for suffix in ["", "/test.asset", "/test.asset/AssetData/Restore/runtime.dmg"] {
                let path = "/System/Library/AssetsV2/com_apple_MobileAsset_\(runtime)\(suffix)"
                let res = classifier.classify(path: path)
                XCTAssertEqual(res.0, "Development")
                XCTAssertEqual(res.1, "Apple")
            }
        }

        let claudeRes = classifier.classify(path: "/Users/test/Library/Application Support/Claude/config.json")
        XCTAssertEqual(claudeRes.0, "Development")
        XCTAssertEqual(claudeRes.1, "Claude")

        let codexRes = classifier.classify(path: "/Users/test/.codex/sessions/1.json")
        XCTAssertEqual(codexRes.0, "Development")
        XCTAssertEqual(codexRes.1, "Codex")

        let codexDocsRes = classifier.classify(path: "/Users/test/Documents/Codex/project/file.txt")
        XCTAssertEqual(codexDocsRes.0, "Development")
        XCTAssertEqual(codexDocsRes.1, "Codex")

        let geminiRes = classifier.classify(path: "/Users/test/.gemini/config")
        XCTAssertEqual(geminiRes.0, "Development")
        XCTAssertEqual(geminiRes.1, "Gemini")

        let cursorRes = classifier.classify(path: "/Users/test/.cursor/extensions")
        XCTAssertEqual(cursorRes.0, "Development")
        XCTAssertEqual(cursorRes.1, "Cursor")

        let vscodeRes = classifier.classify(path: "/Users/test/.vscode/extensions")
        XCTAssertEqual(vscodeRes.0, "Development")
        XCTAssertEqual(vscodeRes.1, "VSCode")

        let copilotRes = classifier.classify(path: "/Users/test/.copilot/config.json")
        XCTAssertEqual(copilotRes.0, "Development")
        XCTAssertEqual(copilotRes.1, "Copilot")

        let androidRes = classifier.classify(path: "/Users/test/Library/Android/sdk")
        XCTAssertEqual(androidRes.0, "Development")
        XCTAssertEqual(androidRes.1, "Android")

        let jetbrainsRes = classifier.classify(path: "/Users/test/Library/Caches/JetBrains/IntelliJIdea")
        XCTAssertEqual(jetbrainsRes.0, "Development")
        XCTAssertEqual(jetbrainsRes.1, "JetBrains")

        let cargoRes = classifier.classify(path: "/Users/test/.cargo/registry/cache")
        XCTAssertEqual(cargoRes.0, "Development")
        XCTAssertEqual(cargoRes.1, "Rust")

        let rustupRes = classifier.classify(path: "/Users/test/.rustup/toolchains/stable")
        XCTAssertEqual(rustupRes.0, "Development")
        XCTAssertEqual(rustupRes.1, "Rust")

        let phpactorRes = classifier.classify(path: "/Users/test/.cache/phpactor/index")
        XCTAssertEqual(phpactorRes.0, "Development")
        XCTAssertEqual(phpactorRes.1, "PHP")

        let composerRes = classifier.classify(path: "/Users/test/Library/Caches/composer/repo")
        XCTAssertEqual(composerRes.0, "Development")
        XCTAssertEqual(composerRes.1, "PHP")

        let psalmRes = classifier.classify(path: "/Users/test/.cache/psalm/cache")
        XCTAssertEqual(psalmRes.0, "Development")
        XCTAssertEqual(psalmRes.1, "PHP")

        let nodeRes = classifier.classify(path: "/Users/test/.npm/_cacache")
        XCTAssertEqual(nodeRes.0, "Development")
        XCTAssertEqual(nodeRes.1, "Node.js")

        let javaRes = classifier.classify(path: "/Users/test/.gradle/caches")
        XCTAssertEqual(javaRes.0, "Development")
        XCTAssertEqual(javaRes.1, "Java")

        let browserAutoRes = classifier.classify(path: "/Users/test/Library/Caches/camoufox/bin")
        XCTAssertEqual(browserAutoRes.0, "Development")
        XCTAssertEqual(browserAutoRes.1, "Browser Automation")

        let pythonRes = classifier.classify(path: "/Users/test/Library/Caches/pip/wheels")
        XCTAssertEqual(pythonRes.0, "Development")
        XCTAssertEqual(pythonRes.1, "Python")

        XCTAssertEqual(classifier.classify(path: "/Users/test/projects/my-app/README.md").0, "Projects")
        XCTAssertEqual(classifier.classify(path: "/Users/test/DataGripProjects/db/query.sql").0, "Projects")
        XCTAssertEqual(classifier.classify(path: "/Users/test/PhpstormProjects/site/index.php").0, "Projects")
        XCTAssertEqual(classifier.classify(path: "/Users/test/Documents/report.pdf").0, "User Data")
        XCTAssertEqual(classifier.classify(path: "/Users/test/Downloads/archive.zip").0, "User Data")
        XCTAssertEqual(classifier.classify(path: "/Users/test/Desktop/screenshot.png").0, "User Data")
        XCTAssertEqual(classifier.classify(path: "/Users/test/Pictures/photo.jpg").0, "User Data")
        XCTAssertEqual(classifier.classify(path: "/Users/test/Pictures/Lightroom/catalog.lrcat").0, "Lightroom Library")
        XCTAssertEqual(classifier.classify(path: "/Users/test/Pictures/Photos Library.photoslibrary").0, "Photo Library")
        XCTAssertEqual(classifier.classify(path: "/Users/test/Library/Mail/V10/MailData").0, "User Data")

        XCTAssertEqual(classifier.classify(path: "/Users/test/.swiftly/bin").0, "Development")
        XCTAssertEqual(classifier.classify(path: "/Users/test/.swiftly/bin").1, "Apple")
        XCTAssertEqual(classifier.classify(path: "/Users/test/.maestro/tests").0, "Development")
        XCTAssertEqual(classifier.classify(path: "/Users/test/Library/Developer/CoreDevice").0, "Development")
        XCTAssertEqual(classifier.classify(path: "/private/tmp/test.log").0, "System Temp")

        let macosSys = classifier.classify(path: "/System/Library/PrivateFrameworks/CoreUI.framework")
        XCTAssertEqual(macosSys.0, "System")
        XCTAssertEqual(macosSys.1, "macOS")
        XCTAssertEqual(classifier.classify(path: "/usr/bin/ls").1, "macOS")

        let dataSysAssets = classifier.classify(path: "/System/Library/AssetsV2/com_apple_MobileAsset_Font7/asset.zip")
        XCTAssertEqual(dataSysAssets.0, "System")
        XCTAssertNil(dataSysAssets.1)
        let dataSysUsrLocal = classifier.classify(path: "/usr/local/bin/tool")
        XCTAssertEqual(dataSysUsrLocal.0, "System")
        XCTAssertNil(dataSysUsrLocal.1)

        let spotlightRes = classifier.classify(path: "/Users/test/Library/Metadata/CoreSpotlight")
        XCTAssertEqual(spotlightRes.0, "System")
        XCTAssertEqual(spotlightRes.1, "Spotlight")
    }

    func testCloudStorageProviderExtraction() {
        let yaml = """
        rules:
          - category: "Cloud Disks"
            path_glob: "/Users/*/Library/CloudStorage"
        """
        let classifier = Classifier(home: "/Users/test", yamlData: Data(yaml.utf8))
        let res = classifier.classify(path: "/Users/test/Library/CloudStorage/GoogleDrive-user@example.com/My Drive/doc.pdf")
        XCTAssertEqual(res.0, "Cloud Disks")
        XCTAssertEqual(res.1, "Google Drive")
    }

    func testDoubleStarAndSingleStarCombinedGlobs() {
        let m1 = GlobMatcher(pattern: "**/IntelliJ IDEA*.app", caseSensitive: false, requireLiteralSeparator: true)
        XCTAssertTrue(m1.matches("/Applications/IntelliJ IDEA CE.app"))
        XCTAssertTrue(m1.matches("/Users/test/Applications/IntelliJ IDEA.app"))
        XCTAssertFalse(m1.matches("/Applications/MyIntelliJ IDEA.app"))

        let m2 = GlobMatcher(pattern: "**/Cursor.app", caseSensitive: false, requireLiteralSeparator: true)
        XCTAssertTrue(m2.matches("/Applications/Cursor.app"))
        XCTAssertFalse(m2.matches("/Applications/NotCursor.app"))
    }

    func testNativePackagesAndCustomContainersAreOpaque() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dvScanner-pkg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        for name in ["Пример с пробелами.app", "Example.bundle", "Example.photoslibrary", "Example.sparsebundle", "Example.xcarchive"] {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            XCTAssertTrue(DiskScanner.isPackageDir(dir.path), "macOS package: \(name)")
            XCTAssertTrue(DiskScanner.isOpaqueDir(dir.path), "opaque package: \(name)")
        }

        for name in ["Example.framework", "Example.sdk", "Example.simruntime", "Example.asset", "Example.mbox", "node_modules", "vendor", "Pods", "DerivedData", ".npm", ".git", ".cargo", ".rustup", "venv", ".venv", ".yarn"] {
            let dir = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            XCTAssertTrue(DiskScanner.isOpaqueDir(dir.path), "custom opaque: \(name)")
        }

        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/projects/my-app/var/cache", knownDir: true))
        XCTAssertFalse(DiskScanner.isOpaqueDir("/Users/test/projects/my-app/var", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Caches/Codex", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Metadata/CoreSpotlight", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/.cache/phpactor", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/.cache/psalm", knownDir: true))
        XCTAssertFalse(DiskScanner.isOpaqueDir("/Users/test/Library/Android/sdk/platforms", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Android/sdk/platforms/android-35", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Android/sdk/ndk/27.0.12077973", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Caches/Google/AndroidStudio2026.1.2", knownDir: true))
        XCTAssertFalse(DiskScanner.isOpaqueDir("/Users/test/Library/Caches/JetBrains", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Caches/JetBrains/PhpStorm2025.3", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/.vscode/extensions/ms-python.python", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/.cache/codex-runtimes", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/.cache/uv", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Application Support/Telegram Desktop", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Caches/Adobe", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Safari", knownDir: true))
        XCTAssertFalse(DiskScanner.isOpaqueDir("/Users/test/Library/Group Containers", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Group Containers/UBF8T346G9.Office", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Application Support/Steam/steamapps/common/Game", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Application Support/Google/Chrome", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/Users/test/Library/Caches/pip", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/usr/share", knownDir: true))
        XCTAssertTrue(DiskScanner.isOpaqueDir("/System/Library/PrivateFrameworks", knownDir: true))

        let ordinary = root.appendingPathComponent("ordinary", isDirectory: true)
        try FileManager.default.createDirectory(at: ordinary, withIntermediateDirectories: true)
        XCTAssertFalse(DiskScanner.isPackageDir(ordinary.path))
        XCTAssertFalse(DiskScanner.isOpaqueDir(ordinary.path))

        let file = root.appendingPathComponent("file.app")
        try Data("not a directory".utf8).write(to: file)
        XCTAssertFalse(DiskScanner.isPackageDir(file.path))
        XCTAssertFalse(DiskScanner.isOpaqueDir(file.path))

        let link = root.appendingPathComponent("alias.bundle")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("Example.bundle"))
        XCTAssertFalse(DiskScanner.isPackageDir(link.path))
        XCTAssertFalse(DiskScanner.isOpaqueDir(link.path))
    }

    func testOpaqueMeasurementPrunesNestedImageMounts() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dvScanner-mount-\(UUID().uuidString)", isDirectory: true)
        let mount = dir.appendingPathComponent("nested.asset/mounted", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data(repeating: 1, count: 8192).write(to: dir.appendingPathComponent("source.dmg"))
        try Data(repeating: 1, count: 16384).write(to: mount.appendingPathComponent("duplicate"))

        let full = DiskScanner.opaqueDirSizePruned(dir: dir.path, excludedMounts: [])
        let pruned = DiskScanner.opaqueDirSize(dir: dir.path, excludedMounts: [mount.path])
        XCTAssertLessThan(pruned, full)
    }

    func testOpaqueDirSizeFastBulkMatchesFTS() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dvScanner-bulk-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("nested/deep", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let f1 = root.appendingPathComponent("a.bin")
        let f2 = sub.appendingPathComponent("b.bin")
        let hardlink = sub.appendingPathComponent("b_hardlink.bin")
        let symlink = root.appendingPathComponent("link_to_a.bin")

        try Data(repeating: 0xAB, count: 12_345).write(to: f1)
        try Data(repeating: 0xCD, count: 25_000).write(to: f2)
        try FileManager.default.linkItem(at: f2, to: hardlink)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: f1)

        let ftsSize = DiskScanner.opaqueDirSizeFastFTS(dir: root.path)
        let bulkSize = DiskScanner.opaqueDirSizeFastBulk(dir: root.path)
        XCTAssertGreaterThan(bulkSize, 0)
        XCTAssertEqual(bulkSize, ftsSize)
    }

    func testFullScannerRunWithBulkAndParallelOpaqueWorkers() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dvScanner-run-\(UUID().uuidString)", isDirectory: true)
        let sub = root.appendingPathComponent("src", isDirectory: true)
        let opaque1 = root.appendingPathComponent("node_modules/pkg", isDirectory: true)
        let opaque2 = root.appendingPathComponent("Example.bundle/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: opaque1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: opaque2, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let f1 = sub.appendingPathComponent("main.swift")
        let f1Link = sub.appendingPathComponent("main_hardlink.swift")
        let fSym = sub.appendingPathComponent("main_symlink.swift")
        try Data(repeating: 0x41, count: 8192).write(to: f1)
        try FileManager.default.linkItem(at: f1, to: f1Link)
        try FileManager.default.createSymbolicLink(at: fSym, withDestinationURL: f1)

        try Data(repeating: 0x42, count: 16384).write(to: opaque1.appendingPathComponent("index.js"))
        try Data(repeating: 0x43, count: 12288).write(to: opaque2.appendingPathComponent("bin"))

        let scanner = DiskScanner(root: root.path)
        let entries = try scanner.run(isCancelled: { false }, onStats: { _ in })

        let regularEntries = entries.filter { !$0.isOpaqueDir }
        let opaqueEntries = entries.filter { $0.isOpaqueDir }

        // Hardlink pair produces 2 entries, only 1 counted with non-zero size; symlink skipped
        XCTAssertEqual(regularEntries.count, 2)
        XCTAssertEqual(regularEntries.reduce(0) { $0 + $1.fileCount }, 1)
        XCTAssertEqual(regularEntries.reduce(0) { $0 + $1.size }, 8192)
        XCTAssertTrue(regularEntries.allSatisfy { $0.mtime > 0 })

        // Both opaque directories measured by workers
        XCTAssertEqual(opaqueEntries.count, 2)
        let nm = opaqueEntries.first { $0.path.hasSuffix("/node_modules") }
        let bundle = opaqueEntries.first { $0.path.hasSuffix("/Example.bundle") }
        XCTAssertEqual(nm?.size, 16384)
        XCTAssertEqual(bundle?.size, 12288)
    }

    func testImageMountsPreserveExplicitRootsAndHostPaths() {
        let images: [[String: Any]] = [
            [
                "image-path": "/assets/runtime.dmg",
                "system-entities": [
                    ["dev-entry": "/dev/disk5"],
                    ["mount-point": "/Library/Runtime"],
                ],
            ],
            [
                "image-path": "/Library/Runtime/nested.dmg",
                "system-entities": [
                    ["mount-point": "/Library/Runtime/Nested"],
                ],
            ],
        ]
        let snapshot = MountSnapshot.fromImagesArray(images)
        let excluded = snapshot.exclusions(forRoot: "/")
        XCTAssertTrue(excluded.contains { PathUtils.startsWith("/Library/Runtime/file", prefix: $0) })
        XCTAssertFalse(excluded.contains { PathUtils.startsWith("/Users/test", prefix: $0) })
        XCTAssertEqual(snapshot.exclusions(forRoot: "/Library/Runtime"), ["/Library/Runtime/Nested"])
        XCTAssertEqual(snapshot.exclusions(forRoot: "/Library/Runtime/subdir").count, 1)
        XCTAssertEqual(snapshot.exclusions(forRoot: "/Library/RuntimeOther").count, 2)
    }

    func testCacheHeaderAndOpaqueValidation() throws {
        XCTAssertTrue(ScanCache.cacheHeaderValid(scannedAt: 100, now: 101, cached: "cur", current: "cur"))
        XCTAssertFalse(ScanCache.cacheHeaderValid(scannedAt: 100, now: 101, cached: nil, current: "cur"))
        XCTAssertFalse(ScanCache.cacheHeaderValid(scannedAt: 100, now: 101, cached: "old", current: "cur"))
        XCTAssertFalse(ScanCache.cacheHeaderValid(scannedAt: 100, now: 400, cached: "cur", current: "cur"))
        XCTAssertFalse(ScanCache.cacheHeaderValid(scannedAt: 102, now: 101, cached: "cur", current: "cur"))

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dvScanner-cache-\(UUID().uuidString)", isDirectory: true)
        let opaque = root.appendingPathComponent("container/runtime.asset", isDirectory: true)
        try FileManager.default.createDirectory(at: opaque, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        var st = stat()
        XCTAssertEqual(lstat(opaque.path, &st), 0)
        let entry = ScanEntry(
            path: opaque.path,
            size: 1024,
            fileCount: 1,
            mtime: UInt64(st.st_mtimespec.tv_sec),
            inode: st.st_ino,
            category: "Apple Development",
            cloudProvider: nil,
            isOpaqueDir: true
        )

        let fp = ScanCache.cacheFingerprint(mounts: "initial", rules: Data("rules".utf8))
        let cache = try ScanCache.openInMemory(fingerprint: fp)
        try cache.save(root: root.path, entries: [entry])
        XCTAssertEqual(cache.load(root: root.path)?.count, 1)

        cache.fingerprint = ScanCache.cacheFingerprint(mounts: "changed", rules: Data("rules".utf8))
        XCTAssertNil(cache.load(root: root.path))

        cache.fingerprint = fp
        try FileManager.default.removeItem(at: opaque)
        XCTAssertNil(cache.load(root: root.path))
    }

    func testBrowserDataAggregationAndListing() {
        let entries = [
            ScanEntry(path: "/root/a/file1.txt", size: 100, fileCount: 1, mtime: 0, inode: 1, category: "User Data", cloudProvider: nil, isOpaqueDir: false),
            ScanEntry(path: "/root/b/app.app", size: 500, fileCount: 1, mtime: 0, inode: 2, category: "Development", cloudProvider: "Apple", isOpaqueDir: true),
            ScanEntry(path: "/root/c/pip.cache", size: 800, fileCount: 1, mtime: 0, inode: 3, category: "Development", cloudProvider: nil, isOpaqueDir: false),
            ScanEntry(path: "/root/d/icloud.dat", size: 300, fileCount: 1, mtime: 0, inode: 4, category: "Cloud Disks", cloudProvider: "iCloud", isOpaqueDir: false),
        ]
        let data = BrowserData.build(root: "/root", entries: entries)
        XCTAssertEqual(data.totalBytes, 1700)
        XCTAssertEqual(data.totalFiles, 4)

        // Development parent item shows total (500 + 800 = 1300), followed by Apple (500), then Other (800) at the bottom
        let devParent = data.mainItems.first { $0.category == "Development" && $0.subLabel == nil }
        XCTAssertEqual(devParent?.size, 1300)
        let devSubs = data.mainItems.filter { $0.category == "Development" && $0.subLabel != nil }
        XCTAssertEqual(devSubs.map(\.subLabel), ["Apple", "Other"])
        XCTAssertEqual(devSubs.map(\.size), [500, 800])

        // Filtering by parent Development shows both Apple and Other entries
        let devAll = data.listDir(dir: "/root", category: "Development", subLabel: nil)
        XCTAssertEqual(devAll.count, 2)
        XCTAssertEqual(data.dirTotal(dir: "/root", category: "Development", subLabel: nil).size, 1300)

        // Filtering by Development -> Other shows only the nil-subLabel entry
        let devOther = data.listDir(dir: "/root", category: "Development", subLabel: "Other")
        XCTAssertEqual(devOther.count, 1)
        XCTAssertEqual(devOther.first?.name, "c")
        XCTAssertEqual(data.dirTotal(dir: "/root", category: "Development", subLabel: "Other").size, 800)

        let icloudRoot = data.listDir(dir: "/root", category: "Cloud Disks", subLabel: "iCloud")
        XCTAssertEqual(icloudRoot.count, 1)
        XCTAssertEqual(icloudRoot.first?.name, "d")
    }
}
