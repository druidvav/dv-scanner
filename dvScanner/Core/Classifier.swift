import Foundation

final class Classifier: @unchecked Sendable {
    struct Rule {
        let category: String
        let subLabel: String?
        let pathStartsWith: String?
        let pathIsAny: [String]?
        let pathGlobs: [GlobMatcher]?
        let filenameGlob: GlobMatcher?
        let filenameIs: String?
    }

    let home: String
    let rules: [Rule]
    let rulesData: Data

    private let cloudStorageBase: String
    private let homeLibrary: String

    init(home: String = FileManager.default.homeDirectoryForCurrentUser.path, yamlData: Data? = nil) {
        self.home = home
        self.cloudStorageBase = (home as NSString).appendingPathComponent("Library/CloudStorage")
        self.homeLibrary = (home as NSString).appendingPathComponent("Library")

        let data = yamlData ?? Self.loadDefaultYAMLData()
        self.rulesData = data
        if let text = String(data: data, encoding: .utf8) {
            self.rules = Self.parseRules(from: text)
        } else {
            self.rules = []
        }
    }

    static func loadDefaultYAMLData() -> Data {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("dvScanner/classifier.yml")
        if let appSupport, let data = try? Data(contentsOf: appSupport) {
            return data
        }
        if let bundled = Bundle.main.url(forResource: "classifier", withExtension: "yml"),
           let data = try? Data(contentsOf: bundled) {
            return data
        }
        return Data()
    }

    func classify(path: String) -> (String, String?) {
        let pathBytes = Array(path.utf8)
        let lastSlash = pathBytes.lastIndex(of: 47 /* '/' */)
        let filenameStart = lastSlash.map { $0 + 1 } ?? 0
        let filenameBytes = Array(pathBytes[filenameStart...])
        let filename = String(decoding: filenameBytes, as: UTF8.self)

        // Precompute ancestor lengths (including full path down to "/") once for all rules.
        var ancestorLengths: [Int] = [pathBytes.count]
        var idx = pathBytes.count - 1
        while idx > 0 {
            if pathBytes[idx] == 47 /* '/' */ {
                ancestorLengths.append(idx)
            }
            idx -= 1
        }
        if pathBytes.first == 47 && ancestorLengths.last != 1 {
            ancestorLengths.append(1)
        }

        for rule in rules {
            if matchRule(rule, path: path, pathBytes: pathBytes, ancestorLengths: ancestorLengths, filename: filename, filenameBytes: filenameBytes) {
                if rule.category == "User Data", findProjectRoot(path: path) != nil {
                    return ("Projects", nil)
                }
                var sub = rule.subLabel
                if rule.category == "Cloud Disks", sub == nil, PathUtils.startsWith(path, prefix: cloudStorageBase) {
                    sub = providerFromCloudStorage(path: path)
                }
                return (rule.category, sub)
            }
        }

        if findProjectRoot(path: path) != nil {
            return ("Projects", nil)
        }

        return ("Other", nil)
    }

    private func matchRule(
        _ rule: Rule,
        path: String,
        pathBytes: [UInt8],
        ancestorLengths: [Int],
        filename: String,
        filenameBytes: [UInt8]
    ) -> Bool {
        if let prefix = rule.pathStartsWith, !PathUtils.startsWith(path, prefix: prefix) {
            return false
        }

        if let anyPaths = rule.pathIsAny, !anyPaths.contains(path) {
            return false
        }

        if let globs = rule.pathGlobs {
            var matched = false
            pathBytes.withUnsafeBufferPointer { buf in
                for matcher in globs {
                    for len in ancestorLengths {
                        let slice = UnsafeBufferPointer(rebasing: buf[0..<len])
                        if matcher.matchesBytes(slice) {
                            matched = true
                            break
                        }
                    }
                    if matched { break }
                }
            }
            if !matched {
                return false
            }
        }

        if let fGlob = rule.filenameGlob {
            let ok = filenameBytes.withUnsafeBufferPointer { buf in
                fGlob.matchesBytes(buf)
            }
            if !ok {
                return false
            }
        }

        if let fIs = rule.filenameIs, filename != fIs {
            return false
        }

        return true
    }

    private func findProjectRoot(path: String) -> String? {
        guard PathUtils.startsWith(path, prefix: home),
              !PathUtils.startsWith(path, prefix: homeLibrary) else {
            return nil
        }

        var st = stat()
        let exists = lstat(path, &st) == 0
        let isDir = exists && (st.st_mode & S_IFMT) == S_IFDIR
        var cur: String
        if isDir {
            cur = path
        } else if let slashIdx = path.lastIndex(of: "/") {
            cur = slashIdx == path.startIndex ? "/" : String(path[..<slashIdx])
        } else {
            cur = ""
        }

        while !cur.isEmpty {
            let gitPath = cur == "/" ? "/.git" : cur + "/.git"
            if access(gitPath, F_OK) == 0 {
                return cur
            }
            if cur == home || cur == homeLibrary || cur == "/" {
                break
            }
            let parent: String
            if let slashIdx = cur.lastIndex(of: "/") {
                parent = slashIdx == cur.startIndex ? "/" : String(cur[..<slashIdx])
            } else {
                break
            }
            if parent == cur {
                break
            }
            cur = parent
        }
        return nil
    }

    private func providerFromCloudStorage(path: String) -> String? {
        guard PathUtils.startsWith(path, prefix: cloudStorageBase), path != cloudStorageBase else {
            return nil
        }
        let prefixWithSlash = cloudStorageBase.hasSuffix("/") ? cloudStorageBase : cloudStorageBase + "/"
        guard path.hasPrefix(prefixWithSlash) else { return nil }
        let rel = String(path.dropFirst(prefixWithSlash.count))
        let comps = rel.split(separator: "/", omittingEmptySubsequences: true)
        guard comps.count >= 2 else { return nil }

        let providerDir = String(comps[0])
        let lower = providerDir.lowercased()
        if lower.hasPrefix("icloud") {
            return "iCloud"
        } else if lower.hasPrefix("onedrive") {
            return "OneDrive"
        } else if lower.hasPrefix("googledrive") || lower.hasPrefix("google drive") {
            return "Google Drive"
        } else if lower.hasPrefix("dropbox") {
            return "Dropbox"
        } else if lower.hasPrefix("box") {
            return "Box"
        } else if lower.hasPrefix("mega") {
            return "MEGA"
        } else if lower.hasPrefix("pcloud") {
            return "pCloud"
        } else if lower.hasPrefix("nextcloud") {
            return "Nextcloud"
        } else if lower.hasPrefix("yandex") {
            return "Yandex Disk"
        } else {
            return providerDir.split(separator: "-").first.map(String.init) ?? providerDir
        }
    }

    // MARK: - YAML Rule Parser

    private struct RawRule {
        var category: String = ""
        var subLabel: String?
        var pathStartsWith: String?
        var pathIsAny: [String]?
        var pathGlob: [String]?
        var filenameGlob: String?
        var filenameIs: String?
    }

    static func parseRules(from yaml: String) -> [Rule] {
        var rawRules: [RawRule] = []
        var current: RawRule?
        var currentListKey: String?

        let lines = yaml.components(separatedBy: .newlines)
        for rawLine in lines {
            let line = stripComment(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "rules:" {
                continue
            }

            if trimmed.hasPrefix("- ") {
                let afterDash = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if let colonIdx = afterDash.firstIndex(of: ":") {
                    // New rule item starting with `- key: value`
                    if let cur = current {
                        rawRules.append(cur)
                    }
                    current = RawRule()
                    currentListKey = nil
                    let key = String(afterDash[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                    let val = unquote(String(afterDash[afterDash.index(after: colonIdx)...]))
                    applyKeyValue(key: key, value: val, to: &current!, activeListKey: &currentListKey)
                } else if let listKey = currentListKey, current != nil {
                    // List element under active key
                    let val = unquote(afterDash)
                    appendListValue(val, toKey: listKey, in: &current!)
                }
            } else if let colonIdx = trimmed.firstIndex(of: ":"), current != nil {
                let key = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let valPart = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                if valPart.isEmpty {
                    currentListKey = key
                } else {
                    currentListKey = nil
                    applyKeyValue(key: key, value: unquote(valPart), to: &current!, activeListKey: &currentListKey)
                }
            }
        }

        if let cur = current {
            rawRules.append(cur)
        }

        return rawRules.compactMap { raw in
            guard !raw.category.isEmpty else { return nil }
            let pathGlobs = raw.pathGlob?.map {
                GlobMatcher(pattern: $0, caseSensitive: false, requireLiteralSeparator: true)
            }
            let filenameGlob = raw.filenameGlob.map {
                GlobMatcher(pattern: $0, caseSensitive: false, requireLiteralSeparator: true)
            }
            return Rule(
                category: raw.category,
                subLabel: raw.subLabel,
                pathStartsWith: raw.pathStartsWith,
                pathIsAny: raw.pathIsAny,
                pathGlobs: pathGlobs,
                filenameGlob: filenameGlob,
                filenameIs: raw.filenameIs
            )
        }
    }

    private static func applyKeyValue(key: String, value: String, to rule: inout RawRule, activeListKey: inout String?) {
        switch key {
        case "category": rule.category = value
        case "sub_label": rule.subLabel = value
        case "path_starts_with": rule.pathStartsWith = value
        case "path_glob": rule.pathGlob = [value]
        case "filename_glob": rule.filenameGlob = value
        case "filename_is": rule.filenameIs = value
        case "path_is_any": rule.pathIsAny = [value]
        default: break
        }
    }

    private static func appendListValue(_ value: String, toKey key: String, in rule: inout RawRule) {
        switch key {
        case "path_glob":
            var arr = rule.pathGlob ?? []
            arr.append(value)
            rule.pathGlob = arr
        case "path_is_any":
            var arr = rule.pathIsAny ?? []
            arr.append(value)
            rule.pathIsAny = arr
        default:
            break
        }
    }

    private static func stripComment(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        for (idx, ch) in line.enumerated() {
            if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "#" && !inSingle && !inDouble {
                let end = line.index(line.startIndex, offsetBy: idx)
                return String(line[..<end])
            }
        }
        return line
    }

    private static func unquote(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.count >= 2 {
            if (t.hasPrefix("\"") && t.hasSuffix("\"")) || (t.hasPrefix("'") && t.hasSuffix("'")) {
                return String(t.dropFirst().dropLast())
            }
        }
        return t
    }
}
