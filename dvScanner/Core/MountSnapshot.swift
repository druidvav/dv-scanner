import Foundation
import Darwin

enum PathUtils {
    /// Component-aware `startsWith`, matching Rust's `Path::starts_with`.
    static func startsWith(_ path: String, prefix: String) -> Bool {
        if prefix == "/" {
            return path.hasPrefix("/")
        }
        let cleanPath = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        let cleanPrefix = prefix.hasSuffix("/") && prefix.count > 1 ? String(prefix.dropLast()) : prefix
        if cleanPath == cleanPrefix {
            return true
        }
        return cleanPath.hasPrefix(cleanPrefix + "/")
    }

    static func canonicalize(_ path: String) -> String {
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return String(cString: resolved)
        }
        return URL(fileURLWithPath: path).standardizedFileURL.path
    }
}

struct MountSnapshot: Sendable {
    var imageMounts: [String]
    var fingerprint: String

    static func load() throws -> MountSnapshot {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = ["info", "-plist"]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        let plistData = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw NSError(
                domain: "MountSnapshot",
                code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: "hdiutil info failed; cannot safely exclude mounted disk images"]
            )
        }

        var snapshot = try fromImagePlist(plistData)
        snapshot.appendGetfsstatMountsAndFingerprint()
        snapshot.normalizeMountPaths()
        snapshot.addDataMountAliases()
        return snapshot
    }

    static func fromImagePlist(_ data: Data) throws -> MountSnapshot {
        let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = obj as? [String: Any] else {
            throw NSError(domain: "MountSnapshot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid hdiutil plist"])
        }
        let images = dict["images"] as? [[String: Any]] ?? []
        return fromImagesArray(images)
    }

    static func fromImagesArray(_ images: [[String: Any]]) -> MountSnapshot {
        var mappings: [(String, String)] = []
        for image in images {
            guard let imagePath = image["image-path"] as? String else { continue }
            let entities = image["system-entities"] as? [[String: Any]] ?? []
            for entity in entities {
                if let mount = entity["mount-point"] as? String {
                    mappings.append((imagePath, mount))
                }
            }
        }
        // Sort and deduplicate
        var unique = Set<String>()
        var deduped: [(String, String)] = []
        for pair in mappings.sorted(by: { ($0.0, $0.1) < ($1.0, $1.1) }) {
            let key = "\(pair.0)\0\(pair.1)"
            if unique.insert(key).inserted {
                deduped.append(pair)
            }
        }
        let mounts = deduped.map { $0.1 }
        let fp = deduped.map { "\($0.0)->\($0.1)" }.joined(separator: "|")
        return MountSnapshot(imageMounts: mounts, fingerprint: fp)
    }

    mutating func normalizeMountPaths() {
        var set = Set<String>()
        var result: [String] = []
        for mount in imageMounts {
            let canonical = PathUtils.canonicalize(mount)
            if set.insert(canonical).inserted {
                result.append(canonical)
            }
        }
        imageMounts = result.sorted()
    }

    mutating func addDataMountAliases() {
        var aliases: [String] = []
        for mount in imageMounts {
            let alias = Self.dataMountAlias(mount)
            var s1 = stat()
            var s2 = stat()
            if stat(mount, &s1) == 0, stat(alias, &s2) == 0 {
                if s1.st_dev == s2.st_dev && s1.st_ino == s2.st_ino {
                    aliases.append(alias)
                }
            }
        }
        var set = Set(imageMounts)
        for alias in aliases {
            set.insert(alias)
        }
        imageMounts = set.sorted()
    }

    private static let excludedVirtualFsTypes: Set<String> = [
        "devicefs",
        "nullfs",
        "autofs",
        "devfs",
    ]

    private mutating func appendGetfsstatMountsAndFingerprint() {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return }
        let capacity = Int(count) + 8
        let bufferSize = Int32(capacity * MemoryLayout<statfs>.stride)
        let ptr = UnsafeMutablePointer<statfs>.allocate(capacity: capacity)
        defer { ptr.deallocate() }
        memset(ptr, 0, capacity * MemoryLayout<statfs>.stride)
        let found = getfsstat(ptr, bufferSize, MNT_NOWAIT)
        guard found > 0 else { return }

        var rows: [String] = []
        for i in 0..<Int(found) {
            var m = ptr[i]
            let on = withUnsafePointer(to: &m.f_mntonname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            let from = withUnsafePointer(to: &m.f_mntfromname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            let fstype = withUnsafePointer(to: &m.f_fstypename) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
            }
            if Self.excludedVirtualFsTypes.contains(fstype) {
                imageMounts.append(on)
            }
            rows.append("\(on)|\(from)|\(fstype)|\(m.f_flags)")
        }
        rows.sort()
        fingerprint += "::" + rows.joined(separator: ";")
    }

    func exclusions(forRoot root: String) -> [String] {
        imageMounts.filter { mount in
            !PathUtils.startsWith(root, prefix: mount)
        }
    }

    static func dataMountAlias(_ mount: String) -> String {
        let dataPrefix = "/System/Volumes/Data"
        if PathUtils.startsWith(mount, prefix: dataPrefix) {
            if mount == dataPrefix {
                return "/"
            }
            let suffix = String(mount.dropFirst(dataPrefix.count))
            return suffix.hasPrefix("/") ? suffix : "/" + suffix
        } else {
            let trimmed = mount.hasPrefix("/") ? String(mount.dropFirst()) : mount
            return trimmed.isEmpty ? dataPrefix : "\(dataPrefix)/\(trimmed)"
        }
    }
}
