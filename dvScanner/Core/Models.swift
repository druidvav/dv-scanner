import Foundation
import Darwin

struct ScanEntry: Sendable, Hashable {
    let path: String
    let size: UInt64
    let fileCount: UInt64
    let mtime: UInt64
    let inode: UInt64
    let category: String
    let cloudProvider: String?
    let isOpaqueDir: Bool
}

struct ScanStats: Sendable {
    var filesScanned: UInt64 = 0
    var dirsScanned: UInt64 = 0
    var bytesFound: UInt64 = 0
    var currentPath: String = ""
    var stage: String = "Scanning"
    var done: Bool = false
    var error: String? = nil
}

enum DirItem: Identifiable, Hashable {
    case dir(path: String, name: String, size: UInt64, count: UInt64)
    case opaqueDir(path: String, name: String, size: UInt64, count: UInt64)
    case file(path: String, name: String, size: UInt64)

    var id: String {
        switch self {
        case .dir(let path, _, _, _): return "d:\(path)"
        case .opaqueDir(let path, _, _, _): return "o:\(path)"
        case .file(let path, _, _): return "f:\(path)"
        }
    }

    var path: String {
        switch self {
        case .dir(let path, _, _, _): return path
        case .opaqueDir(let path, _, _, _): return path
        case .file(let path, _, _): return path
        }
    }

    var name: String {
        switch self {
        case .dir(_, let name, _, _): return name
        case .opaqueDir(_, let name, _, _): return name
        case .file(_, let name, _): return name
        }
    }

    var size: UInt64 {
        switch self {
        case .dir(_, _, let size, _): return size
        case .opaqueDir(_, _, let size, _): return size
        case .file(_, _, let size): return size
        }
    }

    var count: UInt64 {
        switch self {
        case .dir(_, _, _, let count): return count
        case .opaqueDir(_, _, _, let count): return count
        case .file: return 1
        }
    }

    var isDir: Bool {
        if case .dir = self { return true }
        return false
    }

    var isOpaqueDir: Bool {
        if case .opaqueDir = self { return true }
        return false
    }
}

enum Formatters {
    static func formatBytes(_ bytes: UInt64) -> String {
        let k: UInt64 = 1000
        let m = k * 1000
        let g = m * 1000
        let t = g * 1000
        if bytes >= t {
            return String(format: "%.1f TB", Double(bytes) / Double(t))
        } else if bytes >= g {
            return String(format: "%.1f GB", Double(bytes) / Double(g))
        } else if bytes >= m {
            return String(format: "%.1f MB", Double(bytes) / Double(m))
        } else if bytes >= k {
            return String(format: "%.1f KB", Double(bytes) / Double(k))
        } else {
            return "\(bytes) B"
        }
    }

    static func formatCount(_ n: UInt64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static func formatCountShort(_ n: UInt64) -> String {
        if n >= 1_000_000 {
            return String(format: "%.1fM", Double(n) / 1_000_000.0)
        } else if n >= 1_000 {
            return String(format: "%.1fK", Double(n) / 1_000.0)
        } else {
            return "\(n)"
        }
    }

    static func truncatePath(_ path: String, maxLen: Int) -> String {
        guard path.count > maxLen, maxLen >= 4 else { return path }
        let keep = maxLen - 3
        let start = path.index(path.endIndex, offsetBy: -keep)
        return "…" + path[start...]
    }

    static func estimateTotal(path: String) -> UInt64 {
        var stat = statvfs()
        guard statvfs(path, &stat) == 0 else { return 0 }
        let blocks = UInt64(stat.f_blocks)
        let bavail = UInt64(stat.f_bavail)
        let usedBlocks = blocks >= bavail ? (blocks - bavail) : 0
        return usedBlocks * UInt64(stat.f_frsize)
    }
}
