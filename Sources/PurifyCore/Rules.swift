import CBulk
import CryptoKit
import Foundation

/// Reads rule files written in the YARA language and checks files against them.
/// It covers the parts of the language that Apple's own malware rules use. A rule it can't read is skipped and counted, never guessed at.
public final class RuleSet {
    public let count: Int, skipped: [String]
    fileprivate let rules: [Rule]
    private let scanner: OpaquePointer, strings: Int

    public struct Problem: Error { let why: String }

    public init(sources: [String]) {
        var all: [Rule] = [], names: [String: Int] = [:], missed: [String] = [], b = Builder()
        for (n, s) in sources.enumerated() {
            var p = Parser(s)
            while let r = p.nextRule() {
                switch r {
                case .success(var rule):
                    // Each file has its own names, so the same helper rule in two files is not mixed up.
                    let mark = b.mark
                    do {
                        rule.base = b.strings
                        for s in rule.strings { try b.add(s.text) }
                        rule.strings = []
                        try rule.condition.check(names.keys.filter { $0.hasPrefix("\(n):") }.map { String($0.drop { $0 != ":" }.dropFirst()) })
                        for (k, v) in names where k.hasPrefix("\(n):") { rule.links[String(k.dropFirst("\(n):".count))] = v }
                        names["\(n):\(rule.name)"] = all.count; all.append(rule)
                    } catch { b.undo(mark); missed.append(rule.name) }
                case .failure(let name): missed.append(name.why)
                }
            }
        }
        rules = all; skipped = missed; count = all.filter { !$0.hidden }.count; strings = b.strings
        for i in b.lengths.indices where b.lengths[i] < 4 { short.append(String(b.anchors[i], radix: 16)) }
        scanner = mt_make(b.ops, b.ops.count, b.sets, b.sets.count, b.patterns, b.anchors, b.lengths, b.patterns.count, Int32(b.strings))
    }
    deinit { mt_free(scanner) }

    /// The names of the rules this data matches.
    public func matches(_ d: UnsafeRawBufferPointer) -> [String] {
        guard let base = d.bindMemory(to: UInt8.self).baseAddress else { return [] }
        let room = 60_000
        let hits = UnsafeMutablePointer<mt_hit>.allocate(capacity: room); defer { hits.deallocate() }
        let n = mt_scan(scanner, base, d.count, hits, room, 2000)
        var found = [[Int]](repeating: [], count: strings + 1), touched = Set<Int>()
        for i in 0..<n { let k = Int(hits[i].string); found[k].append(Int(hits[i].at)); touched.insert(k) }
        for k in touched where found[k].count > 1 { found[k] = Array(Set(found[k])).sorted() }
        let e = Evaluator(data: UnsafeBufferPointer(start: base, count: d.count), found: found, set: self)
        return rules.indices.filter { !rules[$0].hidden && e.holds($0) }.map { rules[$0].name }
    }

    /// Anchors shorter than four bytes, which cost the most time.
    public private(set) var short: [String] = []

    /// The largest file any rule can match. Larger files are not read.
    public static let largest: Int64 = 200_000_000
}

// MARK: what a rule is made of

private struct Text { var body: Body, ascii = true, wide = false, fold = false, word = false; enum Body { case plain([UInt8]), hex(Piece), regex(Piece) } }
private indirect enum Piece {
    case byte(UInt8, UInt8), set([Bool]), any, all([Piece]), either([Piece]), times(Piece, Int, Int?)
}
private struct Rule {
    var name = "", hidden = false
    var strings: [(name: String, text: Text)] = [], base = 0, links: [String: Int] = [:]
    var condition: Cond = .bool(true)
}
private indirect enum Num {
    case int(Int), size, read(Int, Bool, Num), count(Int), at(Int, Num), loop, math(Character, Num, Num)
}
/// Strings are numbered within their rule. -1 is the one a "for" is looking at.
private enum Some { case any, all, none, number(Int) }
private indirect enum Cond {
    case bool(Bool), and([Cond]), or([Cond]), not(Cond), string(Int), stringAt(Int, Num), stringIn(Int, Num, Num)
    case compare(String, Num, Num), hash(String, Num, Num, String), rule(String), of(Some, [Int]), forStrings(Some, [Int], Cond), forNumbers(Some, Num, Num, Cond)
    func check(_ known: [String]) throws {
        switch self {
        case .rule(let r): if !known.contains(r) { throw RuleSet.Problem(why: r) }
        case .and(let l), .or(let l): for a in l { try a.check(known) }
        case .not(let a), .forStrings(_, _, let a), .forNumbers(_, _, _, let a): try a.check(known)
        default: break
        }
    }
}

// MARK: reading the text

private struct Parser {
    enum Token: Equatable { case word(String), number(Int), text([UInt8]), variable(Character, String), mark(String), end }
    let s: [UInt8]; var i = 0, names: [String] = []
    init(_ t: String) { s = Array(t.utf8) }
    func fail(_ w: String) -> RuleSet.Problem { .init(why: w) }

    func string(_ n: String) throws -> Int { if n.isEmpty { return -1 }; guard let k = names.firstIndex(of: n) else { throw fail("no string \(n)") }; return k }

    mutating func space() {
        while i < s.count {
            if s[i] <= 32 { i += 1 }
            else if s[i] == 47, i + 1 < s.count, s[i + 1] == 47 { while i < s.count, s[i] != 10 { i += 1 } }
            else if s[i] == 47, i + 1 < s.count, s[i + 1] == 42 { i += 2; while i + 1 < s.count, !(s[i] == 42 && s[i + 1] == 47) { i += 1 }; i += 2 }
            else { break }
        }
    }
    static func isName(_ c: UInt8) -> Bool { (c >= 48 && c <= 57) || (c | 32 >= 97 && c | 32 <= 122) || c == 95 }
    mutating func name() -> String { let a = i; while i < s.count, Self.isName(s[i]) { i += 1 }; return String(decoding: s[a..<i], as: UTF8.self) }
    mutating func next() throws -> Token {
        space()
        guard i < s.count else { return .end }
        let c = s[i]
        if c == 34 { return .text(try quoted()) }
        if c == 36 || c == 35 || c == 64 { i += 1; var n = name(); if i < s.count, s[i] == 42, c == 36 { n += "*"; i += 1 }; return .variable(Character(UnicodeScalar(c)), n) }
        if c >= 48 && c <= 57 {
            let w = name()
            if w.hasPrefix("0x") { guard let v = Int(w.dropFirst(2), radix: 16) else { throw fail("number") }; return .number(v) }
            if w.hasSuffix("KB"), let v = Int(w.dropLast(2)) { return .number(v * 1024) }
            if w.hasSuffix("MB"), let v = Int(w.dropLast(2)) { return .number(v * 1_048_576) }
            guard let v = Int(w) else { throw fail("number") }
            return .number(v)
        }
        if Self.isName(c) { var n = name(); while i < s.count, s[i] == 46, i + 1 < s.count, Self.isName(s[i + 1]), n == "hash" { i += 1; n += "." + name() }; return .word(n) }
        let two = i + 1 < s.count ? String(decoding: s[i...i + 1], as: UTF8.self) : ""
        if ["==", "!=", "<=", ">=", ".."].contains(two) { i += 2; return .mark(two) }
        i += 1; return .mark(String(UnicodeScalar(c)))
    }
    mutating func peek() throws -> Token { let at = i; defer { i = at }; return try next() }
    mutating func take(_ t: Token) throws -> Bool { let at = i; if try next() == t { return true }; i = at; return false }
    mutating func need(_ m: String) throws { guard try take(.mark(m)) else { throw fail("expected \(m)") } }

    mutating func quoted() throws -> [UInt8] {
        i += 1; var out: [UInt8] = []
        while i < s.count, s[i] != 34 {
            if s[i] == 92 {
                i += 1; guard i < s.count else { break }
                switch s[i] {
                case 110: out.append(10); case 116: out.append(9); case 114: out.append(13)
                case 120: guard i + 2 < s.count, let v = UInt8(String(decoding: s[i + 1...i + 2], as: UTF8.self), radix: 16) else { throw fail("escape") }; out.append(v); i += 2
                default: out.append(s[i])
                }
            } else { out.append(s[i]) }
            i += 1
        }
        i += 1; return out
    }

    /// The next rule, or what stopped it from being read.
    mutating func nextRule() -> Result<Rule, RuleSet.Problem>? {
        var r = Rule()
        do {
            while true {
                let t = try next()
                if t == .end { return nil }
                if t == .word("import") { _ = try next(); continue }
                if t == .word("private") { r.hidden = true; continue }
                if t == .word("global") { throw fail("global") }
                if t == .word("rule") { break }
            }
            guard case .word(let n) = try next() else { throw fail("name") }
            r.name = n
        } catch { return .failure(fail("unreadable")) }
        let start = i
        do {
            if try take(.mark(":")) { while case .word = try peek() { _ = try next() } }
            try need("{")
            if try take(.word("meta")) { try need(":"); try meta() }
            if try take(.word("strings")) { try need(":"); while case .variable("$", let n) = try peek() { _ = try next(); try need("="); r.strings.append((n, try text())) } }
            guard try take(.word("condition")) else { throw fail("condition") }
            names = r.strings.map(\.name)
            try need(":"); r.condition = try either(); try need("}")
            return .success(r)
        } catch {
            // Carry on at the next rule.
            i = start
            while i + 5 < s.count { if s[i] == 10, s[i + 1] == 125 { i += 2; break }; i += 1 }
            if i + 5 >= s.count { i = s.count }
            return .failure(fail(r.name))
        }
    }
    mutating func meta() throws { while case .word(let w) = try peek(), w != "strings", w != "condition" { _ = try next(); try need("="); if try take(.mark("-")) {}; _ = try next() } }

    mutating func text() throws -> Text {
        space(); var t: Text
        if s[i] == 34 { t = Text(body: .plain(try quoted())) }
        else if s[i] == 123 { i += 1; t = Text(body: .hex(try hex(until: [125]))); i += 1 }
        else if s[i] == 47 { i += 1; var fold = false; let p = try regex(end: 47); i += 1; while i < s.count, s[i] == 105 || s[i] == 115 { if s[i] == 105 { fold = true }; i += 1 }; t = Text(body: .regex(p)); t.fold = fold }
        else { throw fail("string") }
        var ascii = false
        while case .word(let w) = try peek(), w != "condition" {
            _ = try next()
            switch w { case "ascii": ascii = true; case "wide": t.wide = true; case "nocase": t.fold = true; case "fullword": t.word = true; case "private": break; default: throw fail(w) }
        }
        t.ascii = ascii || !t.wide
        return t
    }

    mutating func hex(until ends: Set<UInt8>) throws -> Piece {
        var out: [Piece] = []
        while true {
            space(); guard i < s.count else { throw fail("hex") }
            let c = s[i]
            if ends.contains(c) { return .all(out) }
            if c == 40 {
                var ways: [Piece] = []
                repeat { i += 1; ways.append(try hex(until: [124, 41])) } while s[i] == 124
                i += 1; out.append(.either(ways))
            } else if c == 91 {
                i += 1; let a = i; while i < s.count, s[i] != 93 { i += 1 }
                let part = String(decoding: s[a..<i], as: UTF8.self).filter { $0 != " " }.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }; i += 1
                guard let lo = part.first else { throw fail("jump") }
                let hi = part.count == 1 ? lo : part[1]
                if let hi, hi > 4096 { throw fail("jump") }
                out.append(.times(.any, lo ?? 0, hi))
            } else {
                func digit(_ c: UInt8) throws -> (UInt8, UInt8) { if c == 63 { return (0, 0) }; guard let v = UInt8(String(UnicodeScalar(c)), radix: 16) else { throw fail("hex") }; return (v, 15) }
                guard i + 1 < s.count else { throw fail("hex") }
                let a = try digit(c), b = try digit(s[i + 1]); i += 2
                let m = a.1 << 4 | b.1; out.append(m == 0 ? .any : .byte(a.0 << 4 | b.0, m))
            }
        }
    }

    // A small part of regular expressions: letters, sets, groups, choices and repeats.
    mutating func regex(end: UInt8) throws -> Piece {
        var ways: [Piece] = [], now: [Piece] = []
        while true {
            guard i < s.count, s[i] != 10 else { throw fail("regex") }
            let c = s[i]
            if c == end { break }
            i += 1
            var p: Piece
            switch c {
            case 124: ways.append(.all(now)); now = []; continue
            case 40: if s[i] == 63 { guard s[i + 1] == 58 else { throw fail("regex group") }; i += 2 }; p = try regex(end: 41); i += 1
            case 91: p = .set(try set())
            case 46: var a = [Bool](repeating: true, count: 256); a[10] = false; p = .set(a)
            case 92: p = try escape()
            case 94, 36: throw fail("regex anchor")
            default: p = .byte(c, 255)
            }
            if i < s.count, [42, 43, 63, 123].contains(s[i]) {
                let q = s[i]; i += 1
                switch q {
                case 42: p = .times(p, 0, nil); case 43: p = .times(p, 1, nil); case 63: p = .times(p, 0, 1)
                default:
                    let a = i; while i < s.count, s[i] != 125 { i += 1 }
                    let part = String(decoding: s[a..<i], as: UTF8.self).split(separator: ",", omittingEmptySubsequences: false).map { Int($0) }; i += 1
                    guard let lo = part.first ?? nil, lo <= 512 else { throw fail("regex count") }
                    let hi = part.count == 1 ? lo : part[1]
                    if let hi, hi > 1024 { throw fail("regex count") }
                    p = .times(p, lo, hi)
                }
                if i < s.count, s[i] == 63 { i += 1 }
            }
            now.append(p)
        }
        if ways.isEmpty { return .all(now) }
        return .either(ways + [.all(now)])
    }
    mutating func escape() throws -> Piece {
        let c = s[i]; i += 1
        func made(_ f: (UInt8) -> Bool) -> Piece { .set((0...255).map { f(UInt8($0)) }) }
        switch c {
        case 100: return made { $0 >= 48 && $0 <= 57 }
        case 119: return made { Self.isName($0) }
        case 115: return made { $0 == 32 || ($0 >= 9 && $0 <= 13) }
        case 110: return .byte(10, 255); case 116: return .byte(9, 255); case 114: return .byte(13, 255)
        case 120: guard i + 1 < s.count, let v = UInt8(String(decoding: s[i...i + 1], as: UTF8.self), radix: 16) else { throw fail("escape") }; i += 2; return .byte(v, 255)
        default: if Self.isName(c), c != 95 { throw fail("escape") }; return .byte(c, 255)
        }
    }
    mutating func set() throws -> [Bool] {
        var a = [Bool](repeating: false, count: 256); var not = false, last: UInt8?
        if s[i] == 94 { not = true; i += 1 }
        while i < s.count, s[i] != 93 {
            var c = s[i]; i += 1
            if c == 92 { switch try escape() { case .byte(let b, _): c = b; case .set(let x): for k in 0..<256 where x[k] { a[k] = true }; last = nil; continue; default: break } }
            else if c == 45, let from = last, s[i] != 93 { var to = s[i]; i += 1; if to == 92, case .byte(let b, _) = try escape() { to = b }; if from <= to { for k in from...to { a[Int(k)] = true } }; last = nil; continue }
            a[Int(c)] = true; last = c
        }
        i += 1
        return not ? a.map { !$0 } : a
    }

    // Conditions, loosest first.
    mutating func either() throws -> Cond { var l = [try both()]; while try take(.word("or")) { l.append(try both()) }; return l.count == 1 ? l[0] : .or(l) }
    mutating func both() throws -> Cond { var l = [try single()]; while try take(.word("and")) { l.append(try single()) }; return l.count == 1 ? l[0] : .and(l) }
    mutating func list() throws -> [Int] {
        if try take(.word("them")) { return Array(names.indices) }
        try need("("); var out: [String] = []
        repeat { guard case .variable("$", let n) = try next() else { throw fail("list") }; out.append(n) } while try take(.mark(","))
        try need(")")
        return names.indices.filter { k in out.contains { $0 == names[k] || ($0.hasSuffix("*") && names[k].hasPrefix($0.dropLast())) } }
    }
    mutating func single() throws -> Cond {
        let at = i, t = try next()
        switch t {
        case .word("true"): return .bool(true)
        case .word("false"): return .bool(false)
        case .word("not"): return .not(try single())
        case .word("for"):
            let some = try amount(try next())
            if try take(.word("of")) { let l = try list(); try need(":"); try need("("); let c = try either(); try need(")"); return .forStrings(some, l, c) }
            guard case .word = try next(), try take(.word("in")) else { throw fail("for") }
            try need("("); let a = try sum(); try need(".."); let b = try sum(); try need(")"); try need(":"); try need("("); let c = try either(); try need(")")
            return .forNumbers(some, a, b, c)
        case .word("any"), .word("all"), .word("none"):
            guard try take(.word("of")) else { throw fail("of") }
            return .of(try amount(t), try list())
        case .number(let n): if try take(.word("of")) { return .of(.number(n), try list()) }
        case .variable("$", let n):
            if try take(.word("at")) { return .stringAt(try string(n), try sum()) }
            if try take(.word("in")) { try need("("); let a = try sum(); try need(".."); let b = try sum(); try need(")"); return .stringIn(try string(n), a, b) }
            return .string(try string(n))
        case .word("hash.sha256"):
            try need("("); let a = try sum(); try need(","); let b = try sum(); try need(")"); try need("==")
            guard case .text(let x) = try next() else { throw fail("hash") }
            return .hash("sha256", a, b, String(decoding: x, as: UTF8.self).lowercased())
        case .mark("("):
            // Either a condition in brackets, or a sum in brackets that is then compared.
            if let c = try? inside(), !(try compares()) { return c }
        case .word(let w) where w != "filesize" && !w.hasPrefix("uint") && !w.hasPrefix("int") && w != "i":
            if w.contains(".") || w == "entrypoint" { throw fail(w) }
            return .rule(w)
        default: break
        }
        i = at
        let a = try sum()
        guard case .mark(let o) = try next(), ["==", "!=", "<", ">", "<=", ">="].contains(o) else { throw fail("compare") }
        return .compare(o, a, try sum())
    }
    private mutating func inside() throws -> Cond { let c = try either(); try need(")"); return c }
    private mutating func compares() throws -> Bool { if case .mark(let o) = try peek() { return ["==", "!=", "<", ">", "<=", ">=", "+", "-", "*"].contains(o) }; return false }
    private func amount(_ t: Token) throws -> Some { switch t { case .word("any"): .any; case .word("all"): .all; case .word("none"): .none; case .number(let n): .number(n); default: throw fail("amount") } }
    mutating func sum() throws -> Num {
        var a = try product()
        while case .mark(let o) = try peek(), o == "+" || o == "-" { _ = try next(); a = .math(Character(o), a, try product()) }
        return a
    }
    mutating func product() throws -> Num { var a = try value(); while try take(.mark("*")) { a = .math("*", a, try value()) }; return a }
    mutating func value() throws -> Num {
        switch try next() {
        case .number(let n): return .int(n)
        case .word("filesize"): return .size
        case .word("i"): return .loop
        case .word(let w):
            guard let r = ["uint8": (1, false), "uint16": (2, false), "uint32": (4, false), "uint8be": (1, true), "uint16be": (2, true), "uint32be": (4, true)][w] else { throw fail(w) }
            try need("("); let n = try sum(); try need(")"); return .read(r.0, r.1, n)
        case .variable("#", let n): return .count(try string(n))
        case .variable("@", let n): if try take(.mark("[")) { let k = try sum(); try need("]"); return .at(try string(n), k) }; return .at(try string(n), .int(1))
        case .mark("("): let a = try sum(); try need(")"); return a
        default: throw fail("value")
        }
    }
}

// MARK: getting strings ready for the scanner

private struct Builder {
    var ops: [mt_op] = [], sets: [mt_set] = [], patterns: [mt_pattern] = [], anchors: [UInt32] = [], lengths: [UInt8] = [], strings = 0
    var mark: (Int, Int, Int, Int) { (ops.count, sets.count, patterns.count, strings) }
    mutating func undo(_ m: (Int, Int, Int, Int)) { ops.removeSubrange(m.0...); sets.removeSubrange(m.1...); patterns.removeSubrange(m.2...); anchors.removeSubrange(m.2...); lengths.removeSubrange(m.2...); strings = m.3 }

    mutating func add(_ t: Text) throws {
        let id = Int32(strings); strings += 1
        let p: Piece
        switch t.body { case .plain(let b): p = .all(b.map { .byte($0, 255) }); case .hex(let x), .regex(let x): p = x }
        for wide in [false, true] where wide ? t.wide : t.ascii {
            let start = Int32(ops.count)
            emit(p, wide, t.fold); ops.append(op(MT_DONE))
            // The rarest-looking run of fixed bytes, which the scanner looks for first.
            var runs: [(bytes: [UInt8], lo: Int, hi: Int)] = [], open: [UInt8] = [], from = (0, 0), at = (0, 0)
            func close() { if open.count >= 2 { runs.append((open, from.0, from.1)) }; open = [] }
            func walk(_ q: Piece, _ sure: Bool) {
                switch q {
                case .byte(let v, 255) where sure: if open.isEmpty { from = at }; open.append(v); if wide { open.append(0) }; at.0 += wide ? 2 : 1; at.1 += wide ? 2 : 1
                case .byte, .set, .any: if sure { close() }; at.0 += wide ? 2 : 1; at.1 += wide ? 2 : 1
                case .all(let l): for x in l { walk(x, sure) }
                case .either(let l):
                    if sure { close() }
                    let was = at; var lo = Int.max, hi = 0
                    for x in l { at = was; walk(x, false); lo = min(lo, at.0); hi = max(hi, at.1) }
                    at = (lo, hi)
                case .times(let x, let lo, let hi):
                    for _ in 0..<lo { walk(x, sure) }
                    if sure { close() }
                    if hi != lo { let was = at; walk(x, false); let one = at.1 - was.1; at = (was.0, hi.map { was.1 + one * ($0 - lo) } ?? 1 << 40) }
                }
            }
            walk(p, true); close()
            var best: (score: Int, word: UInt32, n: Int, lo: Int, hi: Int)?
            for r in runs where r.hi - r.lo <= 4096 {
                let n = min(4, r.bytes.count), low = r.bytes.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
                for k in 0...(low.count - n) {
                    let w = Array(low[k..<k + n])
                    var s = n * 40 + Set(w).count * 12 - (r.hi - r.lo) / 4
                    for b in w { if [0, 0xff, 0x20, 0x48, 0x90, 0xcc].contains(b) { s -= wide && b == 0 ? 4 : 14 } else if b >= 97 && b <= 122 { s -= [101, 116, 97, 111, 105, 110, 115, 114].contains(b) ? 5 : 2 } }
                    if best == nil || s > best!.score { best = (s, w.reduce(0) { $0 << 8 | UInt32($1) }, n, r.lo + k, r.hi + k) }
                }
            }
            func keep(_ w: UInt32, _ n: Int, _ lo: Int, _ hi: Int) {
                patterns.append(mt_pattern(ops: start, before_min: Int32(lo), before_max: Int32(hi), string: id, fullword: t.word ? (wide ? 2 : 1) : 0))
                anchors.append(w); lengths.append(UInt8(n))
            }
            if let best { keep(best.word, best.n, best.lo, best.hi); continue }
            // Nothing but half-known bytes such as "a? 79". Look for each byte it could be.
            guard case .all(let l) = p, !wide, let k = l.indices.dropLast().first(where: { k in l[0...(k + 1)].allSatisfy { if case .byte = $0 { true } else if case .any = $0 { true } else { false } } && half(l[k]).count * half(l[k + 1]).count <= 16 }) else { throw RuleSet.Problem(why: "no fixed bytes") }
            var both = Set<UInt32>()
            for a in half(l[k]) { for b in half(l[k + 1]) { both.insert(UInt32(low(a)) << 8 | UInt32(low(b))) } }
            for w in both { keep(w, 2, k, k) }
        }
    }
    private func low(_ b: UInt8) -> UInt8 { b >= 65 && b <= 90 ? b + 32 : b }
    private func half(_ p: Piece) -> [UInt8] { switch p { case .byte(let v, let m): (0...255).map { UInt8($0) }.filter { $0 & m == v }; default: (0...255).map { UInt8($0) } } }
    private func op(_ k: some BinaryInteger, _ v: UInt8 = 0, _ m: UInt8 = 0, fold: Bool = false, x: Int = 0, y: Int = 0) -> mt_op { mt_op(kind: UInt8(k), value: v, mask: m, fold: fold ? 1 : 0, x: Int32(x), y: Int32(y)) }
    private mutating func emit(_ p: Piece, _ wide: Bool, _ fold: Bool) {
        func pad(_ s: inout Builder) { if wide { s.ops.append(s.op(MT_BYTE, 0, 255)) } }
        switch p {
        case .byte(let v, let m): let f = fold && m == 255; ops.append(op(MT_BYTE, f && v >= 65 && v <= 90 ? v + 32 : v, m, fold: f)); pad(&self)
        case .any: ops.append(op(MT_ANY)); pad(&self)
        case .set(var a):
            if fold { for c in 97...122 { let on = a[c] || a[c - 32]; a[c] = on; a[c - 32] = on } }
            var s = mt_set(); withUnsafeMutableBytes(of: &s) { b in let w = b.bindMemory(to: UInt64.self); for c in 0..<256 where a[c] { w[c >> 6] |= 1 << UInt64(c & 63) } }
            ops.append(op(MT_SET, x: sets.count)); sets.append(s); pad(&self)
        case .all(let l): for x in l { emit(x, wide, fold) }
        case .either(let l):
            var ends: [Int] = []
            for (n, x) in l.enumerated() {
                if n == l.count - 1 { emit(x, wide, fold); break }
                let split = ops.count; ops.append(op(MT_SPLIT)); emit(x, wide, fold); ends.append(ops.count); ops.append(op(MT_JUMP))
                ops[split].x = Int32(split + 1); ops[split].y = Int32(ops.count)
            }
            for e in ends { ops[e].x = Int32(ops.count) }
        case .times(let x, let lo, let hi):
            for _ in 0..<lo { emit(x, wide, fold) }
            if let hi {
                var splits: [Int] = []
                for _ in lo..<max(lo, hi) { splits.append(ops.count); ops.append(op(MT_SPLIT)); emit(x, wide, fold) }
                for s in splits { ops[s].x = Int32(s + 1); ops[s].y = Int32(ops.count) }
            } else {
                let split = ops.count; ops.append(op(MT_SPLIT)); emit(x, wide, fold); ops.append(op(MT_JUMP, x: split))
                ops[split].x = Int32(split + 1); ops[split].y = Int32(ops.count)
                // An open-ended gap tries the shortest way first, so it can cross a whole file.
                if case .any = x { ops[split].x = Int32(ops.count); ops[split].y = Int32(split + 1) }
            }
        }
    }
}

// MARK: deciding

private final class Evaluator {
    let data: UnsafeBufferPointer<UInt8>, found: [[Int]], set: RuleSet
    var known: [Bool?], sums: [String: String] = [:]
    init(data: UnsafeBufferPointer<UInt8>, found: [[Int]], set: RuleSet) { self.data = data; self.found = found; self.set = set; known = Array(repeating: nil, count: set.rules.count) }

    func holds(_ i: Int) -> Bool {
        if let k = known[i] { return k }
        known[i] = false
        let r = set.rules[i], v = test(r.condition, r, nil, nil)
        known[i] = v; return v
    }
    private func hits(_ n: Int, _ r: Rule, _ own: Int?) -> [Int] { found[r.base + (n < 0 ? own ?? 0 : n)] }
    private func enough(_ s: Some, _ yes: Int, of all: Int) -> Bool { switch s { case .any: yes > 0; case .all: all > 0 && yes == all; case .none: yes == 0; case .number(let n): yes >= n } }

    /// nil when a value doesn't exist, such as a read past the end. Anything compared with it is false.
    private func value(_ n: Num, _ r: Rule, _ i: Int?, _ own: Int?) -> Int? {
        switch n {
        case .int(let v): return v
        case .size: return data.count
        case .loop: return i
        case .count(let s): return hits(s, r, own).count
        case .at(let s, let k): guard let k = value(k, r, i, own) else { return nil }; let h = hits(s, r, own); return k >= 1 && k <= h.count ? h[k - 1] : nil
        case .read(let n, let big, let o):
            guard let o = value(o, r, i, own), o >= 0, o + n <= data.count else { return nil }
            return (0..<n).reduce(0) { $0 | Int(data[o + $1]) << (8 * (big ? n - 1 - $1 : $1)) }
        case .math(let o, let a, let b):
            guard let a = value(a, r, i, own), let b = value(b, r, i, own) else { return nil }
            return o == "+" ? a &+ b : o == "-" ? a &- b : a &* b
        }
    }
    private func test(_ c: Cond, _ r: Rule, _ i: Int?, _ own: Int?) -> Bool {
        switch c {
        case .bool(let b): return b
        case .and(let l): return l.allSatisfy { test($0, r, i, own) }
        case .or(let l): return l.contains { test($0, r, i, own) }
        case .not(let a): return !test(a, r, i, own)
        case .string(let n): return !hits(n, r, own).isEmpty
        case .stringAt(let n, let v): guard let v = value(v, r, i, own) else { return false }; return hits(n, r, own).contains(v)
        case .stringIn(let n, let a, let b): guard let a = value(a, r, i, own), let b = value(b, r, i, own) else { return false }; return hits(n, r, own).contains { $0 >= a && $0 <= b }
        case .rule(let n): return holds(r.links[n]!)
        case .of(let s, let l): return enough(s, l.reduce(0) { $0 + (found[r.base + $1].isEmpty ? 0 : 1) }, of: l.count)
        case .forStrings(let s, let l, let c): return enough(s, l.filter { test(c, r, i, $0) }.count, of: l.count)
        case .forNumbers(let s, let a, let b, let c):
            guard let a = value(a, r, i, own), let b = value(b, r, i, own), a <= b, b - a < 100_000 else { return false }
            return enough(s, (a...b).filter { test(c, r, $0, own) }.count, of: b - a + 1)
        case .hash(_, let a, let b, let want):
            guard let a = value(a, r, i, own), let n = value(b, r, i, own), a >= 0, n > 0, a + n <= data.count else { return false }
            let key = "\(a),\(n)"
            let sum = sums[key] ?? SHA256.hash(data: UnsafeRawBufferPointer(UnsafeBufferPointer(rebasing: data[a..<a + n]))).map { String(format: "%02x", $0) }.joined()
            sums[key] = sum; return sum == want
        case .compare(let o, let a, let b):
            guard let a = value(a, r, i, own), let b = value(b, r, i, own) else { return false }
            switch o { case "==": return a == b; case "!=": return a != b; case "<": return a < b; case ">": return a > b; case "<=": return a <= b; default: return a >= b }
        }
    }
}
