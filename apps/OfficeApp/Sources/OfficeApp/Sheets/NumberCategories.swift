// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-FM-2: the Format Cells > Number tab's categories. A `NumberSpec` is a category with its options (decimal places,
// 1000 separator, negative-number style, currency symbol, a type from the category's list, a locale) and its `code` is the
// number-format code Excel writes for those choices, so the file says what Excel would say: where Excel has a built-in id
// for the choice (0, 2, 3, 4, 9, 10, 14, 15, 17, 22, 37-40, 41-44, 49 ...) the code is the built-in's own text, which the
// writer turns back into that id. `detect` goes the other way: a code from a file, or typed in the dialog, to the choices
// that make it, or nil where only Custom can say it.
import Foundation

enum NumberCategory: String, CaseIterable {
    case general = "General", number = "Number", currency = "Currency", accounting = "Accounting", date = "Date",
         time = "Time", percentage = "Percentage", fraction = "Fraction", scientific = "Scientific", text = "Text",
         special = "Special", custom = "Custom"
}

struct NumberSpec: Equatable {
    var category: NumberCategory = .general
    /// Decimal places (Number, Currency, Accounting, Percentage, Scientific): 0...30.
    var decimals = 2
    /// The 1000 separator (Number only; Currency and Accounting always have it).
    var thousands = false
    /// How a negative number looks (Number and Currency): 0 minus, 1 red, 2 parentheses, 3 red in parentheses.
    var negative = 0
    /// The currency symbol, an index into `NumberSpec.symbols`.
    var symbol = 1
    /// The entry of the category's type list (Date, Time, Fraction, Special).
    var type = 0
    /// The locale of a date or time, an index into `NumberSpec.locales`.
    var locale = 0

    static let maxDecimals = 30

    // MARK: The lists

    /// Currency symbols: the label and the code that writes it (Excel's own spelling of each).
    static let symbols: [(label: String, code: String)] = [
        ("None", ""), ("$", "\"$\""), ("€", "[$€-2]\\ "), ("£", "[$£-809]"), ("¥", "[$¥-411]"), ("₩", "[$₩-412]"), ("₹", "[$₹-4009]"),
    ]

    /// Locales for dates and times: Excel's `[$-LCID]` tag, which says which language the month and day names are in.
    static let locales: [(label: String, lcid: String)] = [
        ("English (United States)", "409"), ("English (United Kingdom)", "809"), ("German (Germany)", "407"),
        ("French (France)", "40C"), ("Spanish (Spain)", "C0A"), ("Japanese", "411"), ("Chinese (PRC)", "804"), ("Korean", "412"),
    ]

    /// One entry of a type list. `system` follows the computer's own date or time setting (the star in Excel's list);
    /// `plain` is one Excel keeps without a locale tag because it has a built-in id.
    struct Kind { let code: String; var plain = false; var system = false }

    static let dateTypes: [Kind] = [
        Kind(code: "m/d/yyyy", plain: true, system: true), Kind(code: "[$-F800]dddd\\,\\ mmmm\\ dd\\,\\ yyyy", system: true),
        Kind(code: "m/d;@"), Kind(code: "m/d/yy;@"), Kind(code: "mm/dd/yy;@"), Kind(code: "d\\-mmm;@"),
        Kind(code: "d-mmm-yy", plain: true), Kind(code: "dd\\-mmm\\-yyyy;@"), Kind(code: "mmm-yy", plain: true),
        Kind(code: "mmmm\\-yy;@"), Kind(code: "mmmm\\ d\\,\\ yyyy;@"), Kind(code: "m/d/yyyy\\ h:mm\\ AM/PM;@"),
        Kind(code: "m/d/yyyy h:mm", plain: true), Kind(code: "mmmmm;@"), Kind(code: "mmmmm\\-yy;@"),
        Kind(code: "d/m/yyyy;@"), Kind(code: "d/m/yy;@"), Kind(code: "d\\ mmmm\\ yyyy;@"), Kind(code: "yyyy\\-mm\\-dd;@"),
    ]
    static let timeTypes: [Kind] = [
        Kind(code: "[$-F400]h:mm:ss\\ AM/PM", system: true), Kind(code: "h:mm;@"), Kind(code: "h:mm\\ AM/PM;@"),
        Kind(code: "h:mm:ss;@"), Kind(code: "h:mm:ss\\ AM/PM;@"), Kind(code: "[h]:mm:ss;@"), Kind(code: "mm:ss.0;@"),
    ]
    /// Fractions: the label (Excel's) and the code. Excel escapes the space of the custom ones (`#\ ?/2`); its built-ins 12
    /// and 13 are written with a plain one, and keep their ids.
    static let fractionTypes: [(label: String, code: String)] = [
        ("Up to one digit (1/4)", "# ?/?"), ("Up to two digits (21/35)", "# ??/??"), ("Up to three digits (312/943)", "#\\ ???/???"),
        ("As halves (1/2)", "#\\ ?/2"), ("As quarters (2/4)", "#\\ ?/4"), ("As eighths (4/8)", "#\\ ?/8"),
        ("As sixteenths (8/16)", "#\\ ??/16"), ("As tenths (3/10)", "#\\ ?/10"), ("As hundredths (30/100)", "#\\ ??/100"),
    ]
    static let specialTypes: [(label: String, code: String)] = [
        ("Zip Code", "00000"), ("Zip Code + 4", "00000\\-0000"),
        ("Phone Number", "[<=9999999]###\\-####;\\(###\\)\\ ###\\-####"), ("Social Security Number", "000\\-00\\-0000"),
    ]

    /// The entries of the category's type list, as labels: a date or time is shown as its sample would read.
    static func typeLabels(_ c: NumberCategory, sample: Double) -> [String] {
        func show(_ k: Kind) -> String { (k.system ? "*" : "") + NumberFormat.display(.number(sample), k.code).text }
        switch c {
        case .date: return dateTypes.map(show)
        case .time: return timeTypes.map(show)
        case .fraction: return fractionTypes.map(\.label)
        case .special: return specialTypes.map(\.label)
        default: return []
        }
    }

    static func typeCount(_ c: NumberCategory) -> Int {
        switch c {
        case .date: return dateTypes.count
        case .time: return timeTypes.count
        case .fraction: return fractionTypes.count
        case .special: return specialTypes.count
        default: return 0
        }
    }

    // MARK: Spec to code

    private static func body(_ decimals: Int, thousands: Bool) -> String {
        (thousands ? "#,##0" : "0") + (decimals > 0 ? "." + String(repeating: "0", count: decimals) : "")
    }

    /// A number or currency body in one of the four negative styles.
    private static func signed(_ prefix: String, _ b: String, _ negative: Int) -> String {
        switch negative {
        case 1: return prefix + b + ";[Red]" + prefix + b
        case 2: return prefix + b + "_);\\(" + prefix + b + "\\)"
        case 3: return prefix + b + "_);[Red]\\(" + prefix + b + "\\)"
        default: return prefix + b
        }
    }

    /// Whether the type is one Excel tags with the locale (it has names or AM/PM in it), not a plain number of days.
    private static func isNamed(_ code: String) -> Bool {
        let lower = code.lowercased()
        return lower.containsSubstring("mmm") || lower.containsSubstring("dddd") || lower.containsSubstring("am/pm")
    }

    private func kindCode(_ k: Kind) -> String {
        if k.system || k.plain { return k.code }
        let l = NumberSpec.locales[min(max(locale, 0), NumberSpec.locales.count - 1)]
        if locale == 0 && !Self.isNamed(k.code) { return k.code }
        return "[$-" + l.lcid + "]" + k.code
    }

    /// The code these choices make.
    var code: String {
        let d = min(max(decimals, 0), Self.maxDecimals)
        let sym = NumberSpec.symbols[min(max(symbol, 0), NumberSpec.symbols.count - 1)].code
        switch category {
        case .general, .custom: return "General"
        case .text: return "@"
        case .percentage: return Self.body(d, thousands: false) + "%"
        case .scientific: return Self.body(d, thousands: false) + "E+00"
        case .number:
            if thousands, d == 0 || d == 2, negative >= 2 {
                return Xlsx.builtinFormats[(d == 0 ? 37 : 39) + (negative == 3 ? 1 : 0)] ?? "General"
            }
            return Self.signed("", Self.body(d, thousands: thousands), negative)
        case .currency: return Self.signed(sym, Self.body(d, thousands: true), negative)
        case .accounting:
            if sym.isEmpty || sym == "\"$\"", d == 0 || d == 2 {
                return Xlsx.builtinFormats[sym.isEmpty ? (d == 0 ? 41 : 43) : (d == 0 ? 42 : 44)] ?? "General"
            }
            let b = Self.body(d, thousands: true)
            let dash = "\"-\"" + String(repeating: "?", count: d)
            return "_(" + sym + "* " + b + "_);_(" + sym + "* \\(" + b + "\\);_(" + sym + "* " + dash + "_);_(@_)"
        case .date: return kindCode(NumberSpec.dateTypes[min(max(type, 0), NumberSpec.dateTypes.count - 1)])
        case .time: return kindCode(NumberSpec.timeTypes[min(max(type, 0), NumberSpec.timeTypes.count - 1)])
        case .fraction: return NumberSpec.fractionTypes[min(max(type, 0), NumberSpec.fractionTypes.count - 1)].code
        case .special: return NumberSpec.specialTypes[min(max(type, 0), NumberSpec.specialTypes.count - 1)].code
        }
    }

    // MARK: Code to spec

    /// A code with its spelling differences taken out, so `$#,##0.00` and `"$"#,##0.00` and `[$$-409]#,##0.00` are one:
    /// quotes and backslashes dropped (what they quoted stays), `_x` a space, a currency tag its symbol, a trailing `;@` off.
    static func normalised(_ code: String) -> String {
        let c = Array(code)
        var out = ""
        var i = 0
        while i < c.count {
            let ch = c[i]
            if ch == "\"" { i += 1; continue }
            if ch == "\\" { i += 1; if i < c.count { out.append(c[i]); i += 1 }; continue }
            if ch == "_", i + 1 < c.count { out.append(" "); i += 2; continue }
            if ch == "[", let close = c[i...].firstIndex(of: "]") {
                let inner = Array(c[(i + 1) ..< close])
                if inner.first == "$" {
                    out += String(inner.dropFirst().prefix { $0 != "-" })
                } else {
                    out += "[" + String(inner) + "]"
                }
                i = close + 1
                continue
            }
            out.append(ch)
            i += 1
        }
        if out.hasSuffix(";@") { out.removeLast(2) }
        return out
    }

    /// The code without a leading `[$-LCID]` tag, and that tag's locale index (nil where it has none or one this list lacks).
    private static func untagged(_ code: String) -> (code: String, locale: Int?, tagged: Bool) {
        guard code.hasPrefix("[$-"), let close = code.firstIndex(of: "]") else { return (code, nil, false) }
        let lcid = String(code[code.index(code.startIndex, offsetBy: 3) ..< close]).uppercased()
        let rest = String(code[code.index(after: close)...])
        return (rest, locales.firstIndex { $0.lcid == lcid }, true)
    }

    /// The choices that make `code`, or nil where only Custom says it.
    static func detect(_ code: String) -> NumberSpec? {
        if code == "General" || code.isEmpty { return NumberSpec(category: .general) }
        if code == "@" { return NumberSpec(category: .text) }
        let n = normalised(code)
        var s = NumberSpec()
        func hit(_ c: NumberCategory) -> Bool { s.category = c; return normalised(s.code) == n }
        for d in 0 ... maxDecimals {
            s.decimals = d
            s.category = .percentage; if hit(.percentage) { return s }
            if hit(.scientific) { return s }
            for th in [false, true] {
                s.thousands = th
                for neg in 0 ..< 4 { s.negative = neg; if hit(.number) { return s } }
            }
            for sym in 1 ..< symbols.count { s.symbol = sym; for neg in 0 ..< 4 { s.negative = neg; if hit(.currency) { return s } } }
            for sym in 0 ..< symbols.count { s.symbol = sym; if hit(.accounting) { return s } }
        }
        s = NumberSpec()
        for (i, k) in fractionTypes.enumerated() where normalised(k.code) == n { s.category = .fraction; s.type = i; return s }
        for (i, k) in specialTypes.enumerated() where normalised(k.code) == n { s.category = .special; s.type = i; return s }
        let (_, tag, tagged) = untagged(code)
        // A tag naming one of our locales picks the entry that carries it, not the computer's own one with the same text.
        for skipSystem in [tag != nil, false] {
            for (cat, list) in [(NumberCategory.date, dateTypes), (.time, timeTypes)] {
                for (i, k) in list.enumerated() where normalised(k.code) == n && !(skipSystem && k.system) {
                    // A built-in (or the computer's own) format keeps its text whatever tag it carries.
                    if k.system || k.plain || !tagged { return NumberSpec(category: cat, type: i) }
                    guard let t = tag else { return nil }
                    return NumberSpec(category: cat, type: i, locale: t)
                }
            }
        }
        return nil
    }
}
