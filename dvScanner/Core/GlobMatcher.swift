import Foundation

/// Fast, zero-regex glob matcher compatible with Rust `glob::Pattern` options:
/// - `caseSensitive`: false (ASCII case-insensitive by default, Unicode fallback when needed)
/// - `requireLiteralSeparator`: configurable
/// - `requireLiteralLeadingDot`: false
struct GlobMatcher: Sendable {
    private let patternBytes: [UInt8]
    private let caseSensitive: Bool
    private let requireLiteralSeparator: Bool
    let hasWildcards: Bool
    let rawPattern: String

    init(pattern: String, caseSensitive: Bool = false, requireLiteralSeparator: Bool = true) {
        self.rawPattern = pattern
        self.caseSensitive = caseSensitive
        self.requireLiteralSeparator = requireLiteralSeparator
        self.hasWildcards = pattern.contains("*") || pattern.contains("?") || pattern.contains("[")
        if caseSensitive {
            self.patternBytes = Array(pattern.utf8)
        } else {
            self.patternBytes = Array(pattern.lowercased().utf8)
        }
    }

    func matches(_ input: String) -> Bool {
        if caseSensitive {
            return input.utf8.withContiguousStorageIfAvailable { buf in
                Self.matchBytes(pattern: patternBytes, input: UnsafeBufferPointer(start: buf.baseAddress, count: buf.count), requireLiteralSeparator: requireLiteralSeparator)
            } ?? Self.matchBytesArray(pattern: patternBytes, input: Array(input.utf8), requireLiteralSeparator: requireLiteralSeparator)
        } else {
            // Fast ASCII lowercase check, or fallback to String.lowercased() for non-ASCII
            var isAllASCII = true
            for b in input.utf8 where b >= 0x80 {
                isAllASCII = false
                break
            }
            if isAllASCII {
                return input.utf8.withContiguousStorageIfAvailable { buf in
                    Self.matchBytesLowerASCII(pattern: patternBytes, input: buf, requireLiteralSeparator: requireLiteralSeparator)
                } ?? Self.matchBytesLowerASCIIArray(pattern: patternBytes, input: Array(input.utf8), requireLiteralSeparator: requireLiteralSeparator)
            } else {
                let lower = Array(input.lowercased().utf8)
                return Self.matchBytesArray(pattern: patternBytes, input: lower, requireLiteralSeparator: requireLiteralSeparator)
            }
        }
    }

    func matchesBytes(_ input: UnsafeBufferPointer<UInt8>) -> Bool {
        if caseSensitive {
            return Self.matchBytes(pattern: patternBytes, input: input, requireLiteralSeparator: requireLiteralSeparator)
        } else {
            var isAllASCII = true
            for i in 0..<input.count where input[i] >= 0x80 {
                isAllASCII = false
                break
            }
            if isAllASCII {
                return Self.matchBytesLowerASCII(pattern: patternBytes, input: input, requireLiteralSeparator: requireLiteralSeparator)
            } else {
                let str = String(decoding: input, as: UTF8.self).lowercased()
                return Self.matchBytesArray(pattern: patternBytes, input: Array(str.utf8), requireLiteralSeparator: requireLiteralSeparator)
            }
        }
    }

    @inline(__always)
    private static func asciiLower(_ b: UInt8) -> UInt8 {
        (b >= 65 && b <= 90) ? (b + 32) : b
    }

    private static func matchBytesArray(pattern: [UInt8], input: [UInt8], requireLiteralSeparator: Bool) -> Bool {
        input.withUnsafeBufferPointer { buf in
            matchBytes(pattern: pattern, input: buf, requireLiteralSeparator: requireLiteralSeparator)
        }
    }

    private static func matchBytesLowerASCIIArray(pattern: [UInt8], input: [UInt8], requireLiteralSeparator: Bool) -> Bool {
        input.withUnsafeBufferPointer { buf in
            matchBytesLowerASCII(pattern: pattern, input: buf, requireLiteralSeparator: requireLiteralSeparator)
        }
    }

    private static func matchBytes(pattern: [UInt8], input: UnsafeBufferPointer<UInt8>, requireLiteralSeparator: Bool) -> Bool {
        matchImpl(pattern: pattern, pIdx: 0, input: input, iIdx: 0, requireLiteralSeparator: requireLiteralSeparator, lowerASCII: false)
    }

    private static func matchBytesLowerASCII(pattern: [UInt8], input: UnsafeBufferPointer<UInt8>, requireLiteralSeparator: Bool) -> Bool {
        matchImpl(pattern: pattern, pIdx: 0, input: input, iIdx: 0, requireLiteralSeparator: requireLiteralSeparator, lowerASCII: true)
    }

    private static func matchImpl(
        pattern: [UInt8],
        pIdx: Int,
        input: UnsafeBufferPointer<UInt8>,
        iIdx: Int,
        requireLiteralSeparator: Bool,
        lowerASCII: Bool
    ) -> Bool {
        let pCount = pattern.count
        let iCount = input.count
        var p = pIdx
        var i = iIdx

        while p < pCount {
            let pc = pattern[p]
            if pc == 42 /* '*' */ {
                let isDoubleStar = (p + 1 < pCount && pattern[p + 1] == 42)
                if isDoubleStar {
                    let prevIsSepOrStart = (p == 0 || pattern[p - 1] == 47 /* '/' */)
                    var nextP = p + 2
                    let nextIsSep = (nextP < pCount && pattern[nextP] == 47 /* '/' */)
                    if prevIsSepOrStart && nextIsSep {
                        // "**/" matches 0 or more full directory segments
                        nextP += 1
                        var candidateI = i
                        while candidateI <= iCount {
                            if candidateI == i || (candidateI > 0 && input[candidateI - 1] == 47 /* '/' */) {
                                if matchImpl(
                                    pattern: pattern,
                                    pIdx: nextP,
                                    input: input,
                                    iIdx: candidateI,
                                    requireLiteralSeparator: requireLiteralSeparator,
                                    lowerASCII: lowerASCII
                                ) {
                                    return true
                                }
                            }
                            if candidateI == iCount { break }
                            candidateI += 1
                        }
                        return false
                    } else {
                        while nextP < pCount && pattern[nextP] == 42 {
                            nextP += 1
                        }
                        if nextP == pCount {
                            return true
                        }
                        var candidateI = i
                        while candidateI <= iCount {
                            if matchImpl(
                                pattern: pattern,
                                pIdx: nextP,
                                input: input,
                                iIdx: candidateI,
                                requireLiteralSeparator: requireLiteralSeparator,
                                lowerASCII: lowerASCII
                            ) {
                                return true
                            }
                            if candidateI == iCount { break }
                            candidateI += 1
                        }
                        return false
                    }
                } else {
                    var nextP = p + 1
                    while nextP < pCount && pattern[nextP] == 42 && (nextP + 1 >= pCount || pattern[nextP + 1] != 42) {
                        nextP += 1
                    }
                    var candidateI = i
                    while candidateI <= iCount {
                        if matchImpl(
                            pattern: pattern,
                            pIdx: nextP,
                            input: input,
                            iIdx: candidateI,
                            requireLiteralSeparator: requireLiteralSeparator,
                            lowerASCII: lowerASCII
                        ) {
                            return true
                        }
                        if candidateI == iCount { break }
                        if requireLiteralSeparator && input[candidateI] == 47 /* '/' */ {
                            break
                        }
                        candidateI += 1
                    }
                    return false
                }
            } else if pc == 63 /* '?' */ {
                guard i < iCount else { return false }
                let ic = input[i]
                if requireLiteralSeparator && ic == 47 /* '/' */ {
                    return false
                }
                p += 1
                i += 1
            } else if pc == 91 /* '[' */ {
                guard i < iCount else { return false }
                if let closeIdx = findCharClassClose(pattern: pattern, from: p + 1) {
                    let rawIn = input[i]
                    if requireLiteralSeparator && rawIn == 47 /* '/' */ {
                        return false
                    }
                    let ic = lowerASCII ? asciiLower(rawIn) : rawIn
                    guard matchCharClass(pattern: pattern, start: p + 1, end: closeIdx, byte: ic) else {
                        return false
                    }
                    p = closeIdx + 1
                    i += 1
                } else {
                    guard input[i] == 91 else { return false }
                    p += 1
                    i += 1
                }
            } else {
                guard i < iCount else { return false }
                let ic = lowerASCII ? asciiLower(input[i]) : input[i]
                guard pc == ic else { return false }
                p += 1
                i += 1
            }
        }

        return i == iCount
    }

    private static func findCharClassClose(pattern: [UInt8], from start: Int) -> Int? {
        var idx = start
        while idx < pattern.count {
            if pattern[idx] == 93 /* ']' */ {
                return idx
            }
            idx += 1
        }
        return nil
    }

    private static func matchCharClass(pattern: [UInt8], start: Int, end: Int, byte: UInt8) -> Bool {
        var idx = start
        var negated = false
        if idx < end && (pattern[idx] == 33 /* '!' */ || pattern[idx] == 94 /* '^' */) {
            negated = true
            idx += 1
        }
        var matched = false
        while idx < end {
            if idx + 2 < end && pattern[idx + 1] == 45 /* '-' */ {
                let lo = pattern[idx]
                let hi = pattern[idx + 2]
                if byte >= lo && byte <= hi {
                    matched = true
                }
                idx += 3
            } else {
                if byte == pattern[idx] {
                    matched = true
                }
                idx += 1
            }
        }
        return negated ? !matched : matched
    }
}
