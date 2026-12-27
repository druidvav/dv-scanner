import Foundation

struct MainCategoryItem: Identifiable, Hashable {
    let category: String
    let subLabel: String?
    let size: UInt64
    let count: UInt64

    var id: String {
        if let subLabel {
            return "\(category)::\(subLabel)"
        }
        return category
    }

    var isSubLabel: Bool { subLabel != nil }
    var displayTitle: String { subLabel ?? category }
}

struct BrowserData: Sendable {
    struct DirCatKey: Hashable {
        let dir: String
        let category: String
    }

    struct DirCatSubKey: Hashable {
        let dir: String
        let category: String
        let subLabel: String
    }

    struct CatSubKey: Hashable {
        let category: String
        let subLabel: String
    }

    struct LeafEntry: Sendable {
        let path: String
        let name: String
        let size: UInt64
        let fileCount: UInt64
        let category: String
        let subLabel: String?
        let isOpaque: Bool
    }

    let root: String
    let totalBytes: UInt64
    let totalFiles: UInt64
    let dirSizes: [String: UInt64]
    let dirCounts: [String: UInt64]
    let dirSizesByCat: [DirCatKey: UInt64]
    let dirCountsByCat: [DirCatKey: UInt64]
    let dirSizesByCatNone: [DirCatKey: UInt64]
    let dirCountsByCatNone: [DirCatKey: UInt64]
    let dirSizesBySub: [DirCatSubKey: UInt64]
    let dirCountsBySub: [DirCatSubKey: UInt64]
    let directSubdirs: [String: [String]]
    let directLeaves: [String: [LeafEntry]]
    let categoryTotals: [(category: String, size: UInt64, count: UInt64)]
    let subTotals: [String: [(subLabel: String, size: UInt64, count: UInt64)]]
    let mainItems: [MainCategoryItem]

    static func build(
        root: String,
        entries: [ScanEntry],
        onProgress: ((Int, Int) -> Void)? = nil
    ) -> BrowserData {
        var dirSizes: [String: UInt64] = [:]
        var dirCounts: [String: UInt64] = [:]
        var dirSizesByCat: [DirCatKey: UInt64] = [:]
        var dirCountsByCat: [DirCatKey: UInt64] = [:]
        var dirSizesByCatNone: [DirCatKey: UInt64] = [:]
        var dirCountsByCatNone: [DirCatKey: UInt64] = [:]
        var dirSizesBySub: [DirCatSubKey: UInt64] = [:]
        var dirCountsBySub: [DirCatSubKey: UInt64] = [:]
        var seenSubdirs: [String: Set<String>] = [:]
        var directLeaves: [String: [LeafEntry]] = [:]
        var catRemainderSize: [String: UInt64] = [:]
        var catRemainderCount: [String: UInt64] = [:]
        var subSizeMap: [CatSubKey: UInt64] = [:]
        var subCountMap: [CatSubKey: UInt64] = [:]
        var totalBytes: UInt64 = 0
        var totalFiles: UInt64 = 0

        struct SizeCount {
            var size: UInt64 = 0
            var count: UInt64 = 0
        }

        var directDirTotals: [String: SizeCount] = [:]
        var directDirByCat: [DirCatKey: SizeCount] = [:]
        var directDirByCatNone: [DirCatKey: SizeCount] = [:]
        var directDirBySub: [DirCatSubKey: SizeCount] = [:]

        let totalCount = entries.count
        for (idx, entry) in entries.enumerated() {
            if let onProgress, (idx & 0x7FFF) == 0 {
                onProgress(idx, totalCount)
            }
            totalBytes += entry.size
            totalFiles += entry.fileCount

            if let sub = entry.cloudProvider {
                let key = CatSubKey(category: entry.category, subLabel: sub)
                subSizeMap[key, default: 0] += entry.size
                subCountMap[key, default: 0] += entry.fileCount
            } else {
                catRemainderSize[entry.category, default: 0] += entry.size
                catRemainderCount[entry.category, default: 0] += entry.fileCount
            }

            let parent: String
            let name: String
            if let slashIdx = entry.path.lastIndex(of: "/") {
                name = String(entry.path[entry.path.index(after: slashIdx)...])
                parent = slashIdx == entry.path.startIndex ? "/" : String(entry.path[..<slashIdx])
            } else {
                name = entry.path
                parent = ""
            }
            guard !parent.isEmpty else { continue }

            if entry.path != root {
                directLeaves[parent, default: []].append(LeafEntry(
                    path: entry.path,
                    name: name,
                    size: entry.size,
                    fileCount: entry.fileCount,
                    category: entry.category,
                    subLabel: entry.cloudProvider,
                    isOpaque: entry.isOpaqueDir
                ))
            }

            directDirTotals[parent, default: SizeCount()].size += entry.size
            directDirTotals[parent, default: SizeCount()].count += entry.fileCount

            let catKey = DirCatKey(dir: parent, category: entry.category)
            directDirByCat[catKey, default: SizeCount()].size += entry.size
            directDirByCat[catKey, default: SizeCount()].count += entry.fileCount

            if let sub = entry.cloudProvider {
                let subKey = DirCatSubKey(dir: parent, category: entry.category, subLabel: sub)
                directDirBySub[subKey, default: SizeCount()].size += entry.size
                directDirBySub[subKey, default: SizeCount()].count += entry.fileCount
            } else {
                directDirByCatNone[catKey, default: SizeCount()].size += entry.size
                directDirByCatNone[catKey, default: SizeCount()].count += entry.fileCount
            }
        }

        @inline(__always)
        func parentDir(of dir: String) -> String {
            if dir == "/" { return "" }
            guard let slashIdx = dir.lastIndex(of: "/") else { return "" }
            return slashIdx == dir.startIndex ? "/" : String(dir[..<slashIdx])
        }

        // Propagate directory totals up the tree once per unique directory (not once per file)
        for (startDir, sc) in directDirTotals {
            var cur = startDir
            while !cur.isEmpty {
                dirSizes[cur, default: 0] += sc.size
                dirCounts[cur, default: 0] += sc.count
                let curParent = parentDir(of: cur)
                if !curParent.isEmpty && cur != "/" && PathUtils.startsWith(cur, prefix: root) && cur != root {
                    seenSubdirs[curParent, default: []].insert(cur)
                }
                if cur == root || cur == "/" || curParent == cur { break }
                cur = curParent
            }
        }

        for (key, sc) in directDirByCat {
            var cur = key.dir
            while !cur.isEmpty {
                let k = DirCatKey(dir: cur, category: key.category)
                dirSizesByCat[k, default: 0] += sc.size
                dirCountsByCat[k, default: 0] += sc.count
                let curParent = parentDir(of: cur)
                if cur == root || cur == "/" || curParent == cur { break }
                cur = curParent
            }
        }

        for (key, sc) in directDirByCatNone {
            var cur = key.dir
            while !cur.isEmpty {
                let k = DirCatKey(dir: cur, category: key.category)
                dirSizesByCatNone[k, default: 0] += sc.size
                dirCountsByCatNone[k, default: 0] += sc.count
                let curParent = parentDir(of: cur)
                if cur == root || cur == "/" || curParent == cur { break }
                cur = curParent
            }
        }

        for (key, sc) in directDirBySub {
            var cur = key.dir
            while !cur.isEmpty {
                let k = DirCatSubKey(dir: cur, category: key.category, subLabel: key.subLabel)
                dirSizesBySub[k, default: 0] += sc.size
                dirCountsBySub[k, default: 0] += sc.count
                let curParent = parentDir(of: cur)
                if cur == root || cur == "/" || curParent == cur { break }
                cur = curParent
            }
        }

        let directSubdirs = seenSubdirs.mapValues { Array($0) }

        var categoryTotalSizeMap: [String: UInt64] = [:]
        var categoryTotalCountMap: [String: UInt64] = [:]
        for (cat, size) in catRemainderSize {
            categoryTotalSizeMap[cat, default: 0] += size
            categoryTotalCountMap[cat, default: 0] += catRemainderCount[cat] ?? 0
        }
        for (key, size) in subSizeMap {
            categoryTotalSizeMap[key.category, default: 0] += size
            categoryTotalCountMap[key.category, default: 0] += subCountMap[key] ?? 0
        }

        var categoryTotals: [(category: String, size: UInt64, count: UInt64)] = categoryTotalSizeMap.keys.map { cat in
            (
                category: cat,
                size: categoryTotalSizeMap[cat] ?? 0,
                count: categoryTotalCountMap[cat] ?? 0
            )
        }
        categoryTotals.sort { $0.size > $1.size }

        var subTotals: [String: [(subLabel: String, size: UInt64, count: UInt64)]] = [:]
        for (key, size) in subSizeMap {
            let count = subCountMap[key] ?? 0
            subTotals[key.category, default: []].append((subLabel: key.subLabel, size: size, count: count))
        }
        for cat in subTotals.keys {
            let remSize = catRemainderSize[cat] ?? 0
            let remCount = catRemainderCount[cat] ?? 0
            if remSize > 0 || remCount > 0 {
                if let idx = subTotals[cat]?.firstIndex(where: { $0.subLabel == "Other" }) {
                    subTotals[cat]?[idx].size += remSize
                    subTotals[cat]?[idx].count += remCount
                } else {
                    subTotals[cat]?.append((subLabel: "Other", size: remSize, count: remCount))
                }
            }
            subTotals[cat]?.sort { a, b in
                let aIsOther = a.subLabel == "Other"
                let bIsOther = b.subLabel == "Other"
                if aIsOther != bIsOther {
                    return !aIsOther
                }
                return a.size > b.size
            }
        }

        var mainItems: [MainCategoryItem] = []
        for catTotal in categoryTotals {
            mainItems.append(MainCategoryItem(
                category: catTotal.category,
                subLabel: nil,
                size: catTotal.size,
                count: catTotal.count
            ))
            if let subs = subTotals[catTotal.category] {
                for sub in subs {
                    mainItems.append(MainCategoryItem(
                        category: catTotal.category,
                        subLabel: sub.subLabel,
                        size: sub.size,
                        count: sub.count
                    ))
                }
            }
        }

        return BrowserData(
            root: root,
            totalBytes: totalBytes,
            totalFiles: totalFiles,
            dirSizes: dirSizes,
            dirCounts: dirCounts,
            dirSizesByCat: dirSizesByCat,
            dirCountsByCat: dirCountsByCat,
            dirSizesByCatNone: dirSizesByCatNone,
            dirCountsByCatNone: dirCountsByCatNone,
            dirSizesBySub: dirSizesBySub,
            dirCountsBySub: dirCountsBySub,
            directSubdirs: directSubdirs,
            directLeaves: directLeaves,
            categoryTotals: categoryTotals,
            subTotals: subTotals,
            mainItems: mainItems
        )
    }

    func listDir(dir: String, category: String?, subLabel: String?) -> [DirItem] {
        var items: [DirItem] = []

        if let subdirs = directSubdirs[dir] {
            for sub in subdirs {
                let size: UInt64
                let count: UInt64
                if let cat = category, let s = subLabel {
                    if s == "Other" {
                        let noneKey = DirCatKey(dir: sub, category: cat)
                        let subKey = DirCatSubKey(dir: sub, category: cat, subLabel: s)
                        size = (dirSizesByCatNone[noneKey] ?? 0) + (dirSizesBySub[subKey] ?? 0)
                        count = (dirCountsByCatNone[noneKey] ?? 0) + (dirCountsBySub[subKey] ?? 0)
                    } else {
                        let key = DirCatSubKey(dir: sub, category: cat, subLabel: s)
                        size = dirSizesBySub[key] ?? 0
                        count = dirCountsBySub[key] ?? 0
                    }
                } else if let cat = category {
                    let key = DirCatKey(dir: sub, category: cat)
                    size = dirSizesByCat[key] ?? 0
                    count = dirCountsByCat[key] ?? 0
                } else {
                    size = dirSizes[sub] ?? 0
                    count = dirCounts[sub] ?? 0
                }

                if size > 0 || count > 0 {
                    let name = (sub as NSString).lastPathComponent
                    items.append(.dir(path: sub, name: name, size: size, count: count))
                }
            }
        }

        if let leaves = directLeaves[dir] {
            for leaf in leaves {
                if let cat = category, let s = subLabel {
                    if leaf.category != cat { continue }
                    if s == "Other" {
                        if leaf.subLabel != nil && leaf.subLabel != "Other" { continue }
                    } else if leaf.subLabel != s {
                        continue
                    }
                } else if let cat = category {
                    if leaf.category != cat { continue }
                }

                if leaf.isOpaque {
                    items.append(.opaqueDir(path: leaf.path, name: leaf.name, size: leaf.size, count: leaf.fileCount))
                } else {
                    items.append(.file(path: leaf.path, name: leaf.name, size: leaf.size))
                }
            }
        }

        items.sort { $0.size > $1.size }
        return items
    }

    func dirTotal(dir: String, category: String?, subLabel: String?) -> (size: UInt64, count: UInt64) {
        if let cat = category, let s = subLabel {
            if s == "Other" {
                let noneKey = DirCatKey(dir: dir, category: cat)
                let subKey = DirCatSubKey(dir: dir, category: cat, subLabel: s)
                return (
                    (dirSizesByCatNone[noneKey] ?? 0) + (dirSizesBySub[subKey] ?? 0),
                    (dirCountsByCatNone[noneKey] ?? 0) + (dirCountsBySub[subKey] ?? 0)
                )
            } else {
                let key = DirCatSubKey(dir: dir, category: cat, subLabel: s)
                return (dirSizesBySub[key] ?? 0, dirCountsBySub[key] ?? 0)
            }
        } else if let cat = category {
            let key = DirCatKey(dir: dir, category: cat)
            return (dirSizesByCat[key] ?? 0, dirCountsByCat[key] ?? 0)
        } else {
            return (dirSizes[dir] ?? totalBytes, dirCounts[dir] ?? totalFiles)
        }
    }

    func jsonSummary(entries: [ScanEntry]) -> String {
        var byCategory: [String: (UInt64, UInt64)] = [:]
        var cloudByProvider: [String: (UInt64, UInt64)] = [:]
        var totalSize: UInt64 = 0
        var totalCount: UInt64 = 0

        for e in entries {
            let prev = byCategory[e.category] ?? (0, 0)
            byCategory[e.category] = (prev.0 + e.size, prev.1 + e.fileCount)
            totalSize += e.size
            totalCount += e.fileCount

            if e.category == "Cloud Disks" {
                let provider = e.cloudProvider ?? "Unknown"
                let pPrev = cloudByProvider[provider] ?? (0, 0)
                cloudByProvider[provider] = (pPrev.0 + e.size, pPrev.1 + e.fileCount)
            }
        }

        let sortedCats = byCategory.sorted { $0.value.0 > $1.value.0 }
        let catObjects: [[String: Any]] = sortedCats.map { (cat, stats) in
            var obj: [String: Any] = [
                "category": cat.lowercased().replacingOccurrences(of: " ", with: "_"),
                "label": cat,
                "bytes": stats.0,
                "files": stats.1,
            ]
            if cat == "Cloud Disks" && !cloudByProvider.isEmpty {
                let sortedProviders = cloudByProvider.sorted { $0.value.0 > $1.value.0 }
                obj["providers"] = sortedProviders.map { (p, s) in
                    ["provider": p, "bytes": s.0, "files": s.1] as [String: Any]
                }
            }
            return obj
        }

        let rootObj: [String: Any] = [
            "total_bytes": totalSize,
            "total_files": totalCount,
            "categories": catObjects,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: rootObj, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{}"
    }
}
