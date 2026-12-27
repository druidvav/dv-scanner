import CoreFoundation
import Foundation
import Darwin

struct DevInode: Hashable {
    let dev: Int32
    let ino: UInt64
}

final class DiskScanner: @unchecked Sendable {
    static let skipPrefixes: [String] = [
        "/dev",
        "/proc",
        "/sys",
        "/Volumes",
        "/System/Volumes",
        "/.Spotlight-V100",
        "/.fseventsd",
        "/.DocumentRevisions-V100",
        "/private/var/vm",
    ]

    private static let opaquePathSuffixes: [String] = [
        "Claude/Cache",
        "Claude/Code Cache",
        "Default/Cache",
        "Default/Code Cache",
        "var/share",
    ]

    private static let opaqueExactNames: Set<String> = [
        ".cocoapods", ".cursor", ".gemini", ".gradle", ".npm", ".pub-cache",
        ".gem", ".git", ".bundle", ".yarn", ".cargo", ".rustup", "venv", ".venv",
        "node_modules", "homebrew", "cellar", "caskroom", "gems", "deriveddata",
        "vendor", "pods", ".parallels",
    ]

    private static let opaqueNameSuffixes: [String] = [
        ".mirrorsyncdata", ".sparseimage", ".vmwarevm", ".utm", ".simruntime",
        ".sdk", ".framework", ".asset", ".mbox",
    ]

    private static let opaqueExactPaths: Set<String> = [
        "/usr/share",
        "/system/library/perl",
        "/system/library/templates",
        "/system/library/components",
        "/system/library/unifiedassetframework",
        "/system/library/privateframeworks",
        "/system/library/audio",
        "/system/library/screenreader",
        "/system/library/tcl",
        "/system/library/photos",
    ]

    private static let opaquePathMatchers: [GlobMatcher] = [
        "/Users/*/projects/*/var/cache",
        "/Users/*/Library/Caches/Codex",
        "/Users/*/Library/Metadata/CoreSpotlight",
        "/Users/*/.cache/phpactor",
        "/Users/*/.cache/psalm",
        "/Users/*/.cache/codex-runtimes",
        "/Users/*/.cache/chrome-devtools-mcp",
        "/Users/*/.cache/uv",
        "/Users/*/Library/Application Support/Telegram Desktop",
        "/Users/*/Library/Caches/Adobe",
        "/Users/*/Library/Safari",
        "/Users/*/Library/Caches/com.openai.chat",
        "/Users/*/Library/Caches/antigravity",
        "/Users/*/Library/Caches/node-gyp",
        "/Users/*/Library/Caches/composer",
        "/Users/*/Library/Caches/go-build",
        "/Users/*/Library/Caches/pip",
        "/Users/*/Library/Caches/Yarn",
        "/Users/*/Library/Caches/Google/AndroidStudio*",
        "/Users/*/Library/Android/sdk/tools",
    ].map { GlobMatcher(pattern: $0, caseSensitive: false, requireLiteralSeparator: true) }

    private static let opaqueParentMatchers: [GlobMatcher] = [
        "/Users/*/Library/Containers",
        "/Users/*/Library/Group Containers",
        "/Library/Application Support/Adobe",
        "/Users/*/Library/Application Support/Adobe",
        "/Users/*/Library/Application Support/Google",
        "**/Steam/steamapps/common",
        "/Users/*/Library/Caches/JetBrains",
        "/Users/*/Library/Application Support/JetBrains",
        "/Users/*/.vscode/extensions",
        "/Users/*/.codex",
        "/Users/*/Library/Application Support/Codex",
        "/Users/*/Library/Application Support/Antigravity",
        "**/Developer/Xcode/iOS DeviceSupport",
        "**/Developer/Xcode/watchOS DeviceSupport",
        "**/Developer/Xcode/tvOS DeviceSupport",
        "**/CoreSimulator/Devices",
        "**/Library/Android/sdk/platforms",
        "**/Library/Android/sdk/sources",
        "**/Library/Android/sdk/ndk",
        "**/Library/Android/sdk/build-tools",
        "**/Library/Android/sdk/extras",
    ].map { GlobMatcher(pattern: $0, caseSensitive: false, requireLiteralSeparator: true) }

    let root: String
    let classifier: Classifier

    init(root: String, classifier: Classifier = Classifier()) {
        self.root = root
        self.classifier = classifier
    }

    static func isPackageDir(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {
            return false
        }
        return isPackageDirKnownDir(path)
    }

    static func isPackageDirKnownDir(_ path: String) -> Bool {
        var isPkg = false
        path.withCString { cStr in
            let len = strlen(cStr)
            guard let cfUrl = CFURLCreateFromFileSystemRepresentation(
                nil,
                UnsafeRawPointer(cStr).assumingMemoryBound(to: UInt8.self),
                CFIndex(len),
                true
            ) else { return }
            var value: CFTypeRef?
            let ok = CFURLCopyResourcePropertyForKey(cfUrl, kCFURLIsPackageKey, &value, nil)
            if ok, let cfBool = value, CFGetTypeID(cfBool) == CFBooleanGetTypeID() {
                isPkg = CFBooleanGetValue((cfBool as! CFBoolean))
            }
        }
        return isPkg
    }

    static func isOpaqueParent(_ dirPath: String) -> Bool {
        for matcher in opaqueParentMatchers {
            if matcher.matches(dirPath) {
                return true
            }
        }
        return false
    }

    static func isOpaqueDir(_ path: String, knownDir: Bool = false, checkParent: Bool = true) -> Bool {
        for suffix in opaquePathSuffixes {
            if PathUtils.startsWith(path, prefix: "/" + suffix) || path.hasSuffix("/" + suffix) || path == suffix {
                return true
            }
        }

        let name: String
        let parent: String
        if let slashIdx = path.lastIndex(of: "/") {
            name = String(path[path.index(after: slashIdx)...])
            parent = slashIdx == path.startIndex ? "/" : String(path[..<slashIdx])
        } else {
            name = path
            parent = ""
        }

        let lowerName = name.lowercased()
        if lowerName.hasSuffix(".localized") && (parent == "DeviceFS" || parent.hasSuffix("/DeviceFS")) {
            return true
        }

        if opaqueExactNames.contains(lowerName) {
            return true
        }

        for suffix in opaqueNameSuffixes {
            if lowerName.hasSuffix(suffix) {
                return true
            }
        }

        if opaqueExactPaths.contains(path.lowercased()) {
            return true
        }

        for matcher in opaquePathMatchers {
            if matcher.matches(path) {
                return true
            }
        }

        if checkParent && !parent.isEmpty && parent != path {
            if isOpaqueParent(parent) {
                return true
            }
        }

        // Only query LaunchServices kCFURLIsPackageKey when the directory name has an extension.
        if let dotIdx = name.lastIndex(of: "."), dotIdx != name.startIndex {
            return knownDir ? isPackageDirKnownDir(path) : isPackageDir(path)
        }
        return false
    }

    func run(
        isCancelled: @Sendable @escaping () -> Bool,
        onStats: @Sendable @escaping (ScanStats) -> Void
    ) throws -> [ScanEntry] {
        var stats = ScanStats()
        let mounts: MountSnapshot
        do {
            mounts = try MountSnapshot.load()
        } catch {
            stats.done = true
            stats.error = error.localizedDescription
            onStats(stats)
            throw error
        }

        let excludedMounts = mounts.exclusions(forRoot: root)
        var seenInodes = Set<DevInode>()
        var entries: [ScanEntry] = []
        entries.reserveCapacity(8192)

        var dirStack: [String] = []
        var rootStat = stat()
        if lstat(root, &rootStat) == 0 {
            let fileType = rootStat.st_mode & S_IFMT
            if fileType == S_IFDIR {
                if Self.isOpaqueDir(root) {
                    let size = Self.opaqueDirSize(dir: root, excludedMounts: excludedMounts, isCancelled: isCancelled)
                    let mtime = UInt64(max(0, rootStat.st_mtimespec.tv_sec))
                    let (category, cloudProvider) = classifier.classify(path: root)
                    entries.append(ScanEntry(
                        path: root,
                        size: size,
                        fileCount: 1,
                        mtime: mtime,
                        inode: rootStat.st_ino,
                        category: category,
                        cloudProvider: cloudProvider,
                        isOpaqueDir: true
                    ))
                    stats.filesScanned = 1
                    stats.bytesFound = size
                    stats.currentPath = root
                    stats.done = true
                    onStats(stats)
                    return entries
                } else {
                    stats.dirsScanned += 1
                    stats.currentPath = root
                    dirStack.append(root)
                }
            } else if fileType == S_IFREG {
                recordRegularFile(
                    path: root,
                    dev: rootStat.st_dev,
                    ino: rootStat.st_ino,
                    linkCount: UInt32(rootStat.st_nlink),
                    logicalSize: rootStat.st_size,
                    diskBytes: Self.diskUsage(rootStat),
                    mtime: UInt64(max(0, rootStat.st_mtimespec.tv_sec)),
                    seenInodes: &seenInodes,
                    stats: &stats,
                    entries: &entries
                )
                stats.done = true
                onStats(stats)
                return entries
            }
        }

        // Thread-safe shared state for the 5 opaque-directory workers
        final class SharedState: @unchecked Sendable {
            let lock = NSLock()
            var stats: ScanStats
            var lastReportTime: CFAbsoluteTime
            var opaqueEntries: [ScanEntry] = []

            init(stats: ScanStats, lastReportTime: CFAbsoluteTime) {
                self.stats = stats
                self.lastReportTime = lastReportTime
                self.opaqueEntries.reserveCapacity(2048)
            }
        }

        let shared = SharedState(stats: stats, lastReportTime: CFAbsoluteTimeGetCurrent())
        let opaquePool = OperationQueue()
        opaquePool.name = "com.druidvav.dvScanner.opaque"
        opaquePool.qualityOfService = .userInitiated
        opaquePool.maxConcurrentOperationCount = 5

        let enqueueOpaqueDir: (String, UInt64, UInt64) -> Void = { [classifier] path, ino, mtime in
            opaquePool.addOperation {
                if isCancelled() { return }
                let size = Self.opaqueDirSize(dir: path, excludedMounts: excludedMounts, isCancelled: isCancelled)
                if isCancelled() { return }
                let (category, cloudProvider) = classifier.classify(path: path)
                let entry = ScanEntry(
                    path: path,
                    size: size,
                    fileCount: 1,
                    mtime: mtime,
                    inode: ino,
                    category: category,
                    cloudProvider: cloudProvider,
                    isOpaqueDir: true
                )
                var snapshot: ScanStats? = nil
                shared.lock.lock()
                shared.opaqueEntries.append(entry)
                shared.stats.filesScanned += 1
                shared.stats.bytesFound += size
                shared.stats.currentPath = path
                let now = CFAbsoluteTimeGetCurrent()
                if now - shared.lastReportTime >= 0.12 {
                    shared.lastReportTime = now
                    snapshot = shared.stats
                }
                shared.lock.unlock()
                if let snapshot {
                    onStats(snapshot)
                }
            }
        }

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            attrgroup_t(ATTR_CMN_RETURNED_ATTRS) |
            attrgroup_t(ATTR_CMN_NAME) |
            attrgroup_t(ATTR_CMN_OBJTYPE) |
            attrgroup_t(ATTR_CMN_MODTIME) |
            attrgroup_t(ATTR_CMN_FILEID)
        attrList.fileattr =
            attrgroup_t(ATTR_FILE_LINKCOUNT) |
            attrgroup_t(ATTR_FILE_TOTALSIZE) |
            attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let cmnNameBit = attrgroup_t(ATTR_CMN_NAME)
        let cmnObjTypeBit = attrgroup_t(ATTR_CMN_OBJTYPE)
        let cmnModTimeBit = attrgroup_t(ATTR_CMN_MODTIME)
        let cmnFileIDBit = attrgroup_t(ATTR_CMN_FILEID)
        let fileLinkCountBit = attrgroup_t(ATTR_FILE_LINKCOUNT)
        let fileTotalSizeBit = attrgroup_t(ATTR_FILE_TOTALSIZE)
        let fileAllocSizeBit = attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let bufSize = 64 * 1024
        let rawBuf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        defer { rawBuf.deallocate() }

        var localDirsDelta: UInt64 = 0
        var localFilesDelta: UInt64 = 0
        var localBytesDelta: UInt64 = 0
        var lastMainPath = root
        var entryTick: UInt64 = 0

        func flushMainStats(force: Bool = false) {
            var snapshot: ScanStats? = nil
            shared.lock.lock()
            shared.stats.dirsScanned += localDirsDelta
            shared.stats.filesScanned += localFilesDelta
            shared.stats.bytesFound += localBytesDelta
            localDirsDelta = 0
            localFilesDelta = 0
            localBytesDelta = 0
            shared.stats.currentPath = lastMainPath
            shared.stats.stage = "Scanning"
            let now = CFAbsoluteTimeGetCurrent()
            if force || now - shared.lastReportTime >= 0.12 {
                shared.lastReportTime = now
                snapshot = shared.stats
            }
            shared.lock.unlock()
            if let snapshot {
                onStats(snapshot)
            }
        }

        func handleRegular(
            path: String,
            dev: Int32,
            ino: UInt64,
            linkCount: UInt32,
            logicalSize: Int64,
            diskBytes: UInt64,
            mtime: UInt64
        ) {
            if logicalSize > 0 && diskBytes == 0 {
                return
            }
            let size: UInt64
            let fileCount: UInt64
            if linkCount > 1 {
                let key = DevInode(dev: dev, ino: ino)
                (size, fileCount) = seenInodes.insert(key).inserted ? (diskBytes, 1) : (0, 0)
            } else {
                size = diskBytes
                fileCount = 1
            }
            let (category, cloudProvider) = classifier.classify(path: path)
            entries.append(ScanEntry(
                path: path,
                size: size,
                fileCount: fileCount,
                mtime: mtime,
                inode: ino,
                category: category,
                cloudProvider: cloudProvider,
                isOpaqueDir: false
            ))
            localFilesDelta += fileCount
            localBytesDelta += size
            entryTick &+= 1
            if (entryTick & 0x1FF) == 0 {
                flushMainStats()
            }
        }

        func isSkippedPath(_ childPath: String) -> Bool {
            for skip in Self.skipPrefixes {
                if PathUtils.startsWith(childPath, prefix: skip) && !PathUtils.startsWith(root, prefix: skip) {
                    return true
                }
            }
            for mount in excludedMounts {
                if PathUtils.startsWith(childPath, prefix: mount) {
                    return true
                }
            }
            return false
        }

        while let dirPath = dirStack.popLast() {
            if isCancelled() {
                break
            }

            let fd = open(dirPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd < 0 {
                continue
            }

            var dirSt = stat()
            let dirDev: Int32 = (fstat(fd, &dirSt) == 0) ? dirSt.st_dev : 0
            let basePrefix = dirPath == "/" ? "/" : dirPath + "/"
            let childrenAreOpaque = Self.isOpaqueParent(dirPath)
            var fallbackToReaddir = false

            while !isCancelled() {
                let count = getattrlistbulk(fd, &attrList, rawBuf, bufSize, 0)
                if count == 0 {
                    break
                }
                if count < 0 {
                    let err = errno
                    if err == ENOTSUP || err == EINVAL {
                        fallbackToReaddir = true
                    }
                    break
                }

                var entryOffset = 0
                for _ in 0..<count {
                    if isCancelled() { break }

                    let entryBase = rawBuf.advanced(by: entryOffset)
                    let entryLength = entryBase.loadUnaligned(as: UInt32.self)
                    var cursor = entryBase.advanced(by: MemoryLayout<UInt32>.size)

                    let returned = cursor.loadUnaligned(as: attribute_set_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<attribute_set_t>.size)

                    var namePtr: UnsafePointer<CChar>? = nil
                    if (returned.commonattr & cmnNameBit) != 0 {
                        let refPtr = cursor
                        let ref = refPtr.loadUnaligned(as: attrreference_t.self)
                        namePtr = UnsafePointer(refPtr.advanced(by: Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
                        cursor = cursor.advanced(by: MemoryLayout<attrreference_t>.size)
                    }

                    var objType: UInt32 = 0
                    if (returned.commonattr & cmnObjTypeBit) != 0 {
                        objType = cursor.loadUnaligned(as: UInt32.self)
                        cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                    }

                    var mtimeSec: Int = 0
                    if (returned.commonattr & cmnModTimeBit) != 0 {
                        let ts = cursor.loadUnaligned(as: timespec.self)
                        mtimeSec = ts.tv_sec
                        cursor = cursor.advanced(by: MemoryLayout<timespec>.size)
                    }

                    var fileID: UInt64 = 0
                    if (returned.commonattr & cmnFileIDBit) != 0 {
                        fileID = cursor.loadUnaligned(as: UInt64.self)
                        cursor = cursor.advanced(by: MemoryLayout<UInt64>.size)
                    }

                    var linkCount: UInt32 = 1
                    if (returned.fileattr & fileLinkCountBit) != 0 {
                        linkCount = cursor.loadUnaligned(as: UInt32.self)
                        cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                    }

                    var totalSize: Int64 = 0
                    if (returned.fileattr & fileTotalSizeBit) != 0 {
                        totalSize = cursor.loadUnaligned(as: Int64.self)
                        cursor = cursor.advanced(by: MemoryLayout<Int64>.size)
                    }

                    var allocSize: Int64 = 0
                    if (returned.fileattr & fileAllocSizeBit) != 0 {
                        allocSize = cursor.loadUnaligned(as: Int64.self)
                        cursor = cursor.advanced(by: MemoryLayout<Int64>.size)
                    }

                    entryOffset += Int(entryLength)

                    if objType == UInt32(VLNK.rawValue) {
                        continue
                    }

                    guard let namePtr else { continue }
                    let c0 = namePtr[0]
                    if c0 == 46 && (namePtr[1] == 0 || (namePtr[1] == 46 && namePtr[2] == 0)) {
                        continue
                    }

                    let childPath = basePrefix + String(cString: namePtr)
                    if isSkippedPath(childPath) {
                        continue
                    }

                    let mtime = UInt64(max(0, mtimeSec))

                    if objType == UInt32(VDIR.rawValue) {
                        if childrenAreOpaque || Self.isOpaqueDir(childPath, knownDir: true, checkParent: false) {
                            enqueueOpaqueDir(childPath, fileID, mtime)
                        } else {
                            localDirsDelta += 1
                            lastMainPath = childPath
                            dirStack.append(childPath)
                            if (localDirsDelta & 0x1F) == 0 {
                                flushMainStats()
                            }
                        }
                    } else if objType == UInt32(VREG.rawValue) {
                        handleRegular(
                            path: childPath,
                            dev: dirDev,
                            ino: fileID,
                            linkCount: linkCount,
                            logicalSize: totalSize,
                            diskBytes: UInt64(max(0, allocSize)),
                            mtime: mtime
                        )
                    }
                }
            }

            close(fd)

            if fallbackToReaddir && !isCancelled() {
                guard let dir = opendir(dirPath) else { continue }
                defer { closedir(dir) }

                while let entryPtr = readdir(dir) {
                    if isCancelled() { break }
                    if entryPtr.pointee.d_type == DT_LNK { continue }

                    let name = withUnsafePointer(to: &entryPtr.pointee.d_name) {
                        $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                            String(cString: $0)
                        }
                    }
                    if name == "." || name == ".." { continue }

                    let childPath = basePrefix + name
                    if isSkippedPath(childPath) { continue }

                    var st = stat()
                    guard lstat(childPath, &st) == 0 else { continue }
                    let mode = st.st_mode & S_IFMT
                    if mode == S_IFLNK { continue }

                    let mtime = UInt64(max(0, st.st_mtimespec.tv_sec))
                    if mode == S_IFDIR {
                        if childrenAreOpaque || Self.isOpaqueDir(childPath, knownDir: true, checkParent: false) {
                            enqueueOpaqueDir(childPath, st.st_ino, mtime)
                        } else {
                            localDirsDelta += 1
                            lastMainPath = childPath
                            dirStack.append(childPath)
                            if (localDirsDelta & 0x1F) == 0 {
                                flushMainStats()
                            }
                        }
                    } else if mode == S_IFREG {
                        handleRegular(
                            path: childPath,
                            dev: st.st_dev,
                            ino: st.st_ino,
                            linkCount: UInt32(st.st_nlink),
                            logicalSize: st.st_size,
                            diskBytes: Self.diskUsage(st),
                            mtime: mtime
                        )
                    }
                }
            }
        }

        flushMainStats(force: true)

        if isCancelled() {
            opaquePool.cancelAllOperations()
        }
        opaquePool.waitUntilAllOperationsAreFinished()

        shared.lock.lock()
        entries.append(contentsOf: shared.opaqueEntries)
        shared.stats.done = true
        let finalStats = shared.stats
        shared.lock.unlock()

        onStats(finalStats)
        return entries
    }

    private func recordRegularFile(
        path: String,
        dev: Int32,
        ino: UInt64,
        linkCount: UInt32,
        logicalSize: Int64,
        diskBytes: UInt64,
        mtime: UInt64,
        seenInodes: inout Set<DevInode>,
        stats: inout ScanStats,
        entries: inout [ScanEntry]
    ) {
        if logicalSize > 0 && diskBytes == 0 {
            return
        }
        let size: UInt64
        let fileCount: UInt64
        if linkCount > 1 {
            let key = DevInode(dev: dev, ino: ino)
            (size, fileCount) = seenInodes.insert(key).inserted ? (diskBytes, 1) : (0, 0)
        } else {
            size = diskBytes
            fileCount = 1
        }
        let (category, cloudProvider) = classifier.classify(path: path)

        entries.append(ScanEntry(
            path: path,
            size: size,
            fileCount: fileCount,
            mtime: mtime,
            inode: ino,
            category: category,
            cloudProvider: cloudProvider,
            isOpaqueDir: false
        ))

        stats.filesScanned += fileCount
        stats.bytesFound += size
    }

    static func opaqueDirSize(
        dir: String,
        excludedMounts: [String],
        isCancelled: (() -> Bool)? = nil
    ) -> UInt64 {
        let hasNestedExcludedMount = excludedMounts.contains { PathUtils.startsWith($0, prefix: dir) }
        if hasNestedExcludedMount {
            return opaqueDirSizePruned(dir: dir, excludedMounts: excludedMounts)
        }
        return opaqueDirSizeFastBulk(dir: dir, isCancelled: isCancelled)
    }

    /// High-throughput macOS directory size using `getattrlistbulk(2)`.
    /// Reads batches of entries with type, inode, link count, and allocated disk bytes in a single syscall,
    /// avoiding per-file `lstat()` calls. Falls back to `opaqueDirSizeFastFTS` if unsupported.
    static func opaqueDirSizeFastBulk(dir: String, isCancelled: (() -> Bool)? = nil) -> UInt64 {
        let rootFd = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard rootFd >= 0 else {
            var st = stat()
            return lstat(dir, &st) == 0 ? diskUsage(st) : 0
        }

        var rootSt = stat()
        var totalBytes: UInt64 = 0
        if fstat(rootFd, &rootSt) == 0 {
            totalBytes += diskUsage(rootSt)
        }
        close(rootFd)

        var attrList = attrlist()
        attrList.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        attrList.commonattr =
            attrgroup_t(ATTR_CMN_RETURNED_ATTRS) |
            attrgroup_t(ATTR_CMN_NAME) |
            attrgroup_t(ATTR_CMN_OBJTYPE) |
            attrgroup_t(ATTR_CMN_FILEID)
        attrList.fileattr =
            attrgroup_t(ATTR_FILE_LINKCOUNT) |
            attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let bufSize = 64 * 1024
        let rawBuf = UnsafeMutableRawPointer.allocate(byteCount: bufSize, alignment: 8)
        defer { rawBuf.deallocate() }

        var seenHardlinks = Set<UInt64>()
        var stack: [String] = [dir]

        let cmnNameBit = attrgroup_t(ATTR_CMN_NAME)
        let cmnObjTypeBit = attrgroup_t(ATTR_CMN_OBJTYPE)
        let cmnFileIDBit = attrgroup_t(ATTR_CMN_FILEID)
        let fileLinkCountBit = attrgroup_t(ATTR_FILE_LINKCOUNT)
        let fileAllocSizeBit = attrgroup_t(ATTR_FILE_ALLOCSIZE)

        while let current = stack.popLast() {
            if let isCancelled, isCancelled() {
                break
            }
            let fd = open(current, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd < 0 { continue }

            let prefix = current == "/" ? "/" : current + "/"
            var fallbackNeeded = false

            while true {
                if let isCancelled, isCancelled() {
                    break
                }
                let count = getattrlistbulk(fd, &attrList, rawBuf, bufSize, 0)
                if count == 0 {
                    break
                }
                if count < 0 {
                    let err = errno
                    if err == ENOTSUP || err == EINVAL {
                        fallbackNeeded = true
                    }
                    break
                }

                var entryOffset = 0
                for _ in 0..<count {
                    let entryBase = rawBuf.advanced(by: entryOffset)
                    let entryLength = entryBase.loadUnaligned(as: UInt32.self)
                    var cursor = entryBase.advanced(by: MemoryLayout<UInt32>.size)

                    let returned = cursor.loadUnaligned(as: attribute_set_t.self)
                    cursor = cursor.advanced(by: MemoryLayout<attribute_set_t>.size)

                    var namePtr: UnsafePointer<CChar>? = nil
                    if (returned.commonattr & cmnNameBit) != 0 {
                        let refPtr = cursor
                        let ref = refPtr.loadUnaligned(as: attrreference_t.self)
                        namePtr = UnsafePointer(refPtr.advanced(by: Int(ref.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
                        cursor = cursor.advanced(by: MemoryLayout<attrreference_t>.size)
                    }

                    var objType: UInt32 = 0
                    if (returned.commonattr & cmnObjTypeBit) != 0 {
                        objType = cursor.loadUnaligned(as: UInt32.self)
                        cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                    }

                    var fileID: UInt64 = 0
                    if (returned.commonattr & cmnFileIDBit) != 0 {
                        fileID = cursor.loadUnaligned(as: UInt64.self)
                        cursor = cursor.advanced(by: MemoryLayout<UInt64>.size)
                    }

                    var linkCount: UInt32 = 1
                    if (returned.fileattr & fileLinkCountBit) != 0 {
                        linkCount = cursor.loadUnaligned(as: UInt32.self)
                        cursor = cursor.advanced(by: MemoryLayout<UInt32>.size)
                    }

                    var allocSize: Int64 = 0
                    if (returned.fileattr & fileAllocSizeBit) != 0 {
                        allocSize = cursor.loadUnaligned(as: Int64.self)
                        cursor = cursor.advanced(by: MemoryLayout<Int64>.size)
                    }

                    if objType == UInt32(VDIR.rawValue) {
                        if let namePtr {
                            let c0 = namePtr[0]
                            let isDot = (c0 == 46 && namePtr[1] == 0)
                            let isDotDot = (c0 == 46 && namePtr[1] == 46 && namePtr[2] == 0)
                            if !isDot && !isDotDot {
                                stack.append(prefix + String(cString: namePtr))
                            }
                        }
                    } else if allocSize > 0 {
                        if linkCount > 1 && fileID != 0 {
                            if !seenHardlinks.insert(fileID).inserted {
                                entryOffset += Int(entryLength)
                                continue
                            }
                        }
                        totalBytes += UInt64(allocSize)
                    }

                    entryOffset += Int(entryLength)
                }
            }

            close(fd)

            if fallbackNeeded {
                return opaqueDirSizeFastFTS(dir: dir)
            }
        }

        return totalBytes
    }

    /// In-process equivalent of `du -sk -- <dir>` using BSD `fts_open(FTS_PHYSICAL | FTS_NOCHDIR)`.
    /// Avoids spawning thousands of external `/usr/bin/du` processes (~75ms each on macOS).
    static func opaqueDirSizeFastFTS(dir: String) -> UInt64 {
        guard let cPath = strdup(dir) else { return 0 }
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else {
            var st = stat()
            return lstat(dir, &st) == 0 ? diskUsage(st) : 0
        }
        defer { fts_close(fts) }

        var seenHardlinks = Set<DevInode>()
        var totalBlocks: Int64 = 0

        while let ent = fts_read(fts) {
            let info = Int32(ent.pointee.fts_info)
            if info == FTS_DP || info == FTS_ERR || info == FTS_NS || info == FTS_DNR {
                continue
            }
            if let stPtr = ent.pointee.fts_statp {
                if info != FTS_D && stPtr.pointee.st_nlink > 1 {
                    let key = DevInode(dev: stPtr.pointee.st_dev, ino: stPtr.pointee.st_ino)
                    if !seenHardlinks.insert(key).inserted {
                        continue
                    }
                }
                totalBlocks += stPtr.pointee.st_blocks
            }
        }

        return UInt64(max(0, totalBlocks)) * 512
    }

    static func opaqueDirSizePruned(dir: String, excludedMounts: [String]) -> UInt64 {
        var seen = Set<DevInode>()
        var total: UInt64 = 0
        var stack: [String] = [dir]

        var rootSt = stat()
        if lstat(dir, &rootSt) == 0 {
            let key = DevInode(dev: rootSt.st_dev, ino: rootSt.st_ino)
            if seen.insert(key).inserted {
                total += diskUsage(rootSt)
            }
        }

        while let current = stack.popLast() {
            guard let dp = opendir(current) else { continue }
            defer { closedir(dp) }
            let prefix = current == "/" ? "/" : current + "/"

            while let entryPtr = readdir(dp) {
                let name = withUnsafePointer(to: &entryPtr.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
                        String(cString: $0)
                    }
                }
                if name == "." || name == ".." { continue }
                let child = prefix + name
                if excludedMounts.contains(where: { PathUtils.startsWith(child, prefix: $0) }) {
                    continue
                }
                var st = stat()
                guard lstat(child, &st) == 0 else { continue }
                let key = DevInode(dev: st.st_dev, ino: st.st_ino)
                if seen.insert(key).inserted {
                    total += diskUsage(st)
                }
                if (st.st_mode & S_IFMT) == S_IFDIR {
                    stack.append(child)
                }
            }
        }
        return total
    }

    static func diskUsage(_ st: stat) -> UInt64 {
        UInt64(max(0, st.st_blocks)) * 512
    }
}
