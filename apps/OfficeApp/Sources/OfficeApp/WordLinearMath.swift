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
        case atop([Node], [Node])                 // n¦k: one over the other, no bar
        case scripts([Node], sub: [Node]?, sup: [Node]?)
        case rad(deg: [Node]?, [Node])
        case nary(Character, sub: [Node]?, sup: [Node]?, [Node])
        case fn(name: [Node], limit: [Node]?, [Node])
        case applied(String, [Node], first: Bool) // sin⁡〖x〗: a name joined to its argument by U+2061; first: it opens the equation
        case mark                                 // an italic control mark closing an argument (see `body`)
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
    /// What ends the body of an n-ary operator given with ▒ (∑_(k=0)^n▒(n¦k) x^k): the next sign at its own level.
    static let naryBodyEnds: Set<Character> = ["+", "-", "−", "=", "<", ">", "±", "∓", ",", ";", "≤", "≥", "≠"]

    /// Word's OMML for the linear-format text `s`: an `m:oMathPara` when it is to stand on a line of its own, else an
    /// `m:oMath`. Nil for empty input.
    /// Word's built-in equations (Insert > Equation), as linear text this parser builds up exactly as Word does
    /// (WordLinearMathTests.testGalleryMatchesWord holds Word's own markup for each).
    static let gallery: [(name: String, linear: String)] = [
        ("Area of Circle", "A=πr^2"),
        ("Binomial Theorem", "(x+a)^n=∑_(k=0)^n▒(n¦k) x^k a^(n-k)"),
        ("Expansion of a Sum", "(1+x)^n=1+nx/1!+(n(n-1)x^2)/2!+⋯"),
        ("Fourier Series", "f(x)=a_0+∑_(n=1)^∞▒(a_n  cos\u{2061}〖nπx/L〗+b_n  sin\u{2061}〖nπx/L〗 )"),
        ("Pythagorean Theorem", "a^2+b^2=c^2"),
        ("Quadratic Formula", "x=(-b±√(b^2-4ac))/2a"),
        ("Taylor Expansion", "e^x=1+x/1!+x^2/2!+x^3/3!+⋯,    -∞<x<∞"),
        ("Trig Identity 1", "sin\u{2061}α±sin\u{2061}β=2 sin\u{2061}〖1/2(α±β)〗  cos\u{2061}〖1/2(α∓β)〗"),
        ("Trig Identity 2", "cos\u{2061}α+cos\u{2061}β=2 cos\u{2061}〖1/2(α+β)〗  cos\u{2061}〖1/2(α-β)〗"),
    ]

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
        /// The stop characters of the sequence being read, so an n-ary body read inside it ends there too.
        var stops: Set<Character> = []
        /// How many n-ary bodies (given with ▒) and function arguments (sin⁡..) the parser is inside. Word builds such
        /// an argument up a second time, which leaves an italic control mark after each numerator in it, and at the
        /// end of an n-ary body (gallery: Binomial, Fourier, Trig Identity 1 and 2).
        var body = 0

        var peek: Character? { i < chars.count ? chars[i] : nil }

        static func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber }

        mutating func skipSpaces() { while peek == " " { i += 1 } }

        /// Items up to (not including) a character in `stop`, or the end.
        mutating func sequence(until stop: Set<Character>) -> [Node] {
            let outer = stops
            stops = stop
            defer { stops = outer }
            var out: [Node] = []
            while let c = peek, !stop.contains(c) {
                if c == " " {
                    // A space separates operands and is dropped, but one after a comma or semicolon is kept as text
                    // ("⋯,    -∞<x<∞" keeps its four spaces in Word's markup).
                    i += 1
                    if case .text(let t)? = out.last, let l = t.last, l == "," || l == ";" || l == " " { out.append(.text(" ")) }
                    continue
                }
                if c == "/" || c == "¦", let num = out.popLast() {
                    i += 1
                    skipSpaces()
                    let den = denominator()
                    let top = WordLinearMath.argument(num) + (body > 0 ? [.mark] : [])
                    out.append(c == "/" ? .frac(top, den) : .atop(top, den))
                    continue
                }
                var o = operand()
                // A script takes the last letter of a run of letters (πr^2: r squared), or the number it ends with.
                if peek == "^" || peek == "_", case .text(let w) = o, w.count > 1, let k = WordLinearMath.scriptBaseStart(w) {
                    out.append(.text(String(w[..<k])))
                    o = .text(String(w[k...]))
                }
                out.append(scripted(o))
            }
            return WordLinearMath.merged(out)
        }

        /// What stands under a fraction bar: the operand after it with the factors written straight on (1/2(α±β): 2(α±β)).
        mutating func denominator() -> [Node] {
            var d = [scripted(operand())]
            while let c = peek, Parser.isWord(c) || c == "(" || c == "√" { d.append(scripted(operand())) }
            return d.count == 1 ? WordLinearMath.argument(d[0]) : WordLinearMath.merged(d)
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
                if peek == "▒" {  // the body follows the mark, up to the next sign at this level
                    i += 1
                    skipSpaces()
                    body += 1
                    defer { body -= 1 }
                    return .nary(c, sub: sub, sup: sup, sequence(until: stops.union(WordLinearMath.naryBodyEnds)) + [.mark])
                }
                skipSpaces()
                let e: [Node] = peek == nil ? [] : WordLinearMath.argument(scripted(operand()))
                return .nary(c, sub: sub, sup: sup, e)
            }
            if Parser.isWord(c) {
                let start = i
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
                if peek == "\u{2061}" {  // function application: the name and its argument, 〖..〗 an invisible group
                    i += 1
                    body += 1
                    defer { body -= 1 }
                    if peek == "〖" {
                        i += 1
                        let e = sequence(until: ["〗"])
                        if peek == "〗" { i += 1 }
                        return .applied(word, e, first: start == 0)
                    }
                    return .applied(word, [scripted(operand())], first: start == 0)
                }
                if peek == "!" { word.append("!"); i += 1 }  // a factorial belongs to its number (x/1!)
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

    /// Where the base of a script starts in the run `w`: its trailing digits, or else its last letter; nil for one character.
    static func scriptBaseStart(_ w: String) -> String.Index? {
        guard let last = w.last, last != "!" else { return nil }
        var k = w.index(before: w.endIndex)
        if last.isNumber { while k > w.startIndex, w[w.index(before: k)].isNumber { k = w.index(before: k) } }
        return k == w.startIndex ? nil : k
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
        case .atop(let a, let b):
            return "<m:f><m:fPr><m:type m:val=\"noBar\"/>" + ctrl + "</m:fPr>" + arg("num", a) + arg("den", b) + "</m:f>"
        case .mark: return ctrl
        case .applied(let name, let e, let first):
            // The name closes with the look of what stood before it: upright only when nothing did.
            return "<m:func><m:funcPr>" + ctrl + "</m:funcPr><m:fName>" + run(name, upright: true) + (first ? ctrlUpright : ctrl) + "</m:fName>"
                + arg("e", e) + "</m:func>"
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
