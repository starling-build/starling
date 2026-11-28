// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-OB-5: Word's equation "linear format" (UnicodeMath, what one types into Word's equation box) built up into the OMML
// Word itself writes for it. The markup copies Word's own output for the inputs in test/lab/wobeq (eq-lab.ps1,
// word-win/linear.xml): one run per stretch of plain text with spaces dropped, Cambria Math runs, a control-properties
// element (italic) in every object's properties, and the parentheses around an argument of /, ^, _ and the radical taken
// away. Covered: a/b, x^2, x_1, x_1^2, √(x), √(n&x), (..) [..] {..┤ brackets, n-ary operators with limits, sin x and
// the other function names, lim_(..), ■(..&..@..) matrices, █(..@..) equation arrays and combining accents.

import Foundation

enum WordLinearMath {
    indirect enum Node: Equatable {
        case text(String)
        case plain(String)                        // a function name (upright)
        case frac([Node], [Node])
        case scripts([Node], sub: [Node]?, sup: [Node]?)
        case rad(deg: [Node]?, [Node])
        case nary(Character, sub: [Node]?, sup: [Node]?, [Node])
        case fn(name: [Node], limit: [Node]?, [Node])
        case delim(String, String, [Node])
        case matrix([[[Node]]])
        case eqArr([[Node]])
        case acc(Character, [Node])
    }

    static let functions: Set<String> = ["sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh", "coth",
                                         "arcsin", "arccos", "arctan", "log", "ln", "lg", "exp", "lim", "max", "min",
                                         "det", "gcd", "arg", "deg", "dim", "sup", "inf"]
    static let naryOps: Set<Character> = ["∑", "∏", "∐", "∫", "∬", "∭", "∮", "∯", "∰", "⋃", "⋂", "⋁", "⋀"]
    static let closers: [Character: Character] = ["(": ")", "[": "]", "{": "}", "⟨": "⟩"]

    /// Word's OMML for the linear-format text `s`: an `m:oMathPara` when it is to stand on a line of its own, else an
    /// `m:oMath`. Nil for empty input.
    static func omml(_ s: String, display: Bool) -> String? {
        var p = Parser(chars: Array(s))
        let nodes = p.sequence(until: [])
        guard !nodes.isEmpty else { return nil }
        let body = "<m:oMath>" + xml(nodes) + "</m:oMath>"
        return display ? "<m:oMathPara>" + body + "</m:oMathPara>" : body
    }

    // MARK: parsing

    struct Parser {
        var chars: [Character]
        var i = 0

        var peek: Character? { i < chars.count ? chars[i] : nil }

        static func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }

        mutating func skipSpaces() { while peek == " " { i += 1 } }

        /// Items up to (not including) a character in `stop`, or the end.
        mutating func sequence(until stop: Set<Character>) -> [Node] {
            var out: [Node] = []
            while let c = peek, !stop.contains(c) {
                if c == " " { i += 1; continue }
                if c == "/", let num = out.popLast() {
                    i += 1
                    skipSpaces()
                    let den = scripted(operand())
                    out.append(.frac(WordLinearMath.argument(num), WordLinearMath.argument(den)))
                    continue
                }
                out.append(scripted(operand()))
            }
            return WordLinearMath.merged(out)
        }

        /// One operand, before any scripts.
        mutating func operand() -> Node {
            guard let c = peek else { return .text("") }
            if let close = WordLinearMath.closers[c] {
                i += 1
                let inner = sequence(until: [close, "┤"])
                var end = String(close)
                if peek == "┤" { end = "" }
                if peek != nil { i += 1 }
                return .delim(String(c), end, inner)
            }
            if c == "√" {
                i += 1
                let arg = groupArgument()
                if let amp = arg.firstIndex(of: "&") {
                    var d = Parser(chars: Array(arg[..<amp])), e = Parser(chars: Array(arg[arg.index(after: amp)...]))
                    return .rad(deg: d.sequence(until: []), e.sequence(until: []))
                }
                var e = Parser(chars: arg)
                return .rad(deg: nil, e.sequence(until: []))
            }
            if c == "■" || c == "█" {
                i += 1
                let rows = groupArgument().split(separator: "@", omittingEmptySubsequences: false)
                if c == "█" {
                    return .eqArr(rows.map { var p = Parser(chars: Array($0)); return p.sequence(until: []) })
                }
                return .matrix(rows.map { $0.split(separator: "&", omittingEmptySubsequences: false).map {
                    var p = Parser(chars: Array($0)); return p.sequence(until: [])
                } })
            }
            if WordLinearMath.naryOps.contains(c) {
                i += 1
                let (sub, sup) = limits()
                skipSpaces()
                let e: [Node] = peek == nil ? [] : WordLinearMath.argument(scripted(operand()))
                return .nary(c, sub: sub, sup: sup, e)
            }
            if Parser.isWord(c) {
                var word = ""
                while let d = peek, Parser.isWord(d), d.unicodeScalars.count == 1 { word.append(d); i += 1 }
                if word.isEmpty, let d = peek {  // a letter with a combining accent: â
                    i += 1
                    var scalars = d.unicodeScalars
                    let mark = scalars.removeLast()
                    return .acc(Character(mark), [.text(String(String.UnicodeScalarView(scalars)))])
                }
                if WordLinearMath.functions.contains(word), peek == " " || peek == "_" {
                    var limit: [Node]?
                    if peek == "_" { i += 1; limit = WordLinearMath.argument(operand()) }
                    skipSpaces()
                    let e: [Node] = peek == nil ? [] : [scripted(operand())]
                    return .fn(name: [.plain(word)], limit: limit, e)
                }
                return .text(word)
            }
            i += 1
            return .text(String(c))
        }

        /// The characters of a parenthesised argument (√(..), ■(..)) without its parentheses; nested ones kept.
        mutating func groupArgument() -> [Character] {
            guard peek == "(" else {
                let start = i
                while let d = peek, Parser.isWord(d) { i += 1 }
                return Array(chars[start..<i])
            }
            i += 1
            var depth = 0, out: [Character] = []
            while let d = peek {
                i += 1
                if d == "(" { depth += 1 } else if d == ")" { if depth == 0 { break }; depth -= 1 }
                out.append(d)
            }
            return out
        }

        mutating func limits() -> ([Node]?, [Node]?) {
            var sub: [Node]?, sup: [Node]?
            while let c = peek, c == "_" || c == "^" {
                i += 1
                let a = WordLinearMath.argument(operand())
                if c == "_" { sub = a } else { sup = a }
            }
            return (sub, sup)
        }

        mutating func scripted(_ base: Node) -> Node {
            guard peek == "_" || peek == "^" else { return base }
            let (sub, sup) = limits()
            return .scripts([base], sub: sub, sup: sup)
        }
    }

    /// An argument of /, ^, _ or a radical: a bracketed group gives up its parentheses.
    static func argument(_ n: Node) -> [Node] {
        if case .delim("(", ")", let inner) = n { return inner }
        return [n]
    }

    /// Neighbouring plain text becomes one run, as Word writes it.
    static func merged(_ nodes: [Node]) -> [Node] {
        var out: [Node] = []
        for n in nodes {
            if case .text(let b) = n, case .text(let a)? = out.last { out[out.count - 1] = .text(a + b) } else { out.append(n) }
        }
        return out.filter { $0 != .text("") }
    }

    // MARK: writing

    static let fonts = "<w:rFonts w:ascii=\"Cambria Math\" w:hAnsi=\"Cambria Math\"/>"
    static let ctrl = "<m:ctrlPr><w:rPr>" + fonts + "<w:i/></w:rPr></m:ctrlPr>"
    static let ctrlUpright = "<m:ctrlPr><w:rPr>" + fonts + "</w:rPr></m:ctrlPr>"

    static func escaped(_ s: String) -> String {
        var o = ""
        for c in s {
            switch c { case "&": o += "&amp;"; case "<": o += "&lt;"; case ">": o += "&gt;"; case "\"": o += "&quot;"; default: o.append(c) }
        }
        return o
    }

    static func run(_ t: String, upright: Bool = false) -> String {
        "<m:r>" + (upright ? "<m:rPr><m:sty m:val=\"p\"/></m:rPr>" : "") + "<w:rPr>" + fonts + "</w:rPr><m:t>" + escaped(t) + "</m:t></m:r>"
    }

    static func xml(_ nodes: [Node]) -> String { nodes.map(xml).joined() }

    static func arg(_ tag: String, _ nodes: [Node]?, trailing: String = "") -> String {
        guard let nodes else { return "<m:\(tag)/>" }
        return "<m:\(tag)>" + xml(nodes) + trailing + "</m:\(tag)>"
    }

    static func xml(_ n: Node) -> String {
        switch n {
        case .text(let t): return run(t)
        case .plain(let t): return run(t, upright: true)
        case .frac(let a, let b):
            return "<m:f><m:fPr>" + ctrl + "</m:fPr>" + arg("num", a) + arg("den", b) + "</m:f>"
        case .scripts(let e, let sub, let sup):
            let tag = sub != nil && sup != nil ? "sSubSup" : sub != nil ? "sSub" : "sSup"
            return "<m:\(tag)><m:\(tag)Pr>" + ctrl + "</m:\(tag)Pr>" + arg("e", e)
                + (sub.map { arg("sub", $0) } ?? "") + (sup.map { arg("sup", $0) } ?? "") + "</m:\(tag)>"
        case .rad(let deg, let e):
            return "<m:rad><m:radPr>" + (deg == nil ? "<m:degHide m:val=\"1\"/>" : "") + ctrl + "</m:radPr>"
                + arg("deg", deg) + arg("e", e) + "</m:rad>"
        case .nary(let c, let sub, let sup, let e):
            var pr = c == "∫" ? "" : "<m:chr m:val=\"\(escaped(String(c)))\"/>"
            if sub == nil { pr += "<m:subHide m:val=\"1\"/>" }
            if sup == nil { pr += "<m:supHide m:val=\"1\"/>" }
            return "<m:nary><m:naryPr>" + pr + ctrl + "</m:naryPr>" + arg("sub", sub) + arg("sup", sup) + arg("e", e) + "</m:nary>"
        case .fn(let name, let limit, let e):
            // A function whose name carries a limit (lim_(n→∞)): Word closes each argument with control properties,
            // upright inside the limit object and italic outside it.
            guard let limit else {
                return "<m:func><m:funcPr>" + ctrlUpright + "</m:funcPr>" + arg("fName", name) + arg("e", e) + "</m:func>"
            }
            let low = "<m:limLow><m:limLowPr>" + ctrl + "</m:limLowPr>" + arg("e", name, trailing: ctrlUpright)
                + "<m:lim>" + xml(limit) + ctrlUpright + "</m:lim></m:limLow>"
            return "<m:func><m:funcPr>" + ctrlUpright + "</m:funcPr><m:fName>" + low + ctrl + "</m:fName>"
                + arg("e", e, trailing: ctrl) + "</m:func>"
        case .delim(let beg, let end, let inner):
            var pr = ""
            if beg != "(" || end != ")" { pr = "<m:begChr m:val=\"\(escaped(beg))\"/><m:endChr m:val=\"\(escaped(end))\"/>" }
            // An open-ended bracket ({..┤) closes its argument with control properties too; a closed one does not.
            return "<m:d><m:dPr>" + pr + ctrl + "</m:dPr>" + arg("e", inner, trailing: end.isEmpty ? ctrl : "") + "</m:d>"
        case .matrix(let rows):
            let cols = rows.map(\.count).max() ?? 1
            let rs = rows.map { r in "<m:mr>" + r.map { arg("e", $0, trailing: ctrl) }.joined() + "</m:mr>" }.joined()
            return "<m:m><m:mPr><m:mcs><m:mc><m:mcPr><m:count m:val=\"\(cols)\"/><m:mcJc m:val=\"center\"/></m:mcPr></m:mc></m:mcs>"
                + ctrl + "</m:mPr>" + rs + "</m:m>"
        case .eqArr(let rows):
            return "<m:eqArr><m:eqArrPr>" + ctrl + "</m:eqArrPr>" + rows.map { arg("e", $0, trailing: ctrl) }.joined() + "</m:eqArr>"
        case .acc(let mark, let e):
            let pr = mark == "\u{302}" ? "" : "<m:chr m:val=\"\(escaped(String(mark)))\"/>"
            return "<m:acc><m:accPr>" + pr + ctrl + "</m:accPr>" + arg("e", e) + "</m:acc>"
        }
    }
}
