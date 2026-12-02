// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A series' trendline: what Excel offers under Chart Design > Add Chart Element > Trendline, fitted the way Excel fits it.

import Foundation
import Flutter
import FlutterSwiftBridge

struct ChartTrendline: Equatable {
    enum Kind: Equatable {
        case linear, exponential, logarithmic, power
        /// Order 2 to 6.
        case polynomial(Int)
        /// Period 2 or more.
        case movingAverage(Int)

        /// `c:trendlineType`'s value.
        var typeName: String {
            switch self {
            case .linear: return "linear"
            case .exponential: return "exp"
            case .logarithmic: return "log"
            case .power: return "power"
            case .polynomial: return "poly"
            case .movingAverage: return "movingAvg"
            }
        }
        /// What a person calls it.
        var title: String {
            switch self {
            case .linear: return "Linear"
            case .exponential: return "Exponential"
            case .logarithmic: return "Logarithmic"
            case .power: return "Power"
            case .polynomial(let k): return "Polynomial (order \(k))"
            case .movingAverage(let p): return "Moving Average (\(p) periods)"
            }
        }
    }

    var kind: Kind = .linear
    var color: Color? = nil
    var width: Double = 2.25
    /// The name the file gives it (`c:name`); nil is Excel's own, "Linear (Sales)".
    var name: String? = nil
    /// The equation and the R-squared shown beside the line (`c:dispEq`, `c:dispRSqr`).
    var equation = false
    var rSquared = false
    /// How far the line runs on past the points' last x and back before the first, in x units (`c:forward`, `c:backward`; a category
    /// chart's x is the category's place, 1, 2, 3, ...). Not for a moving average.
    var forward = 0.0
    var backward = 0.0

    init(kind: Kind = .linear, color: Color? = nil, width: Double = 2.25, name: String? = nil, equation: Bool = false, rSquared: Bool = false,
         forward: Double = 0, backward: Double = 0) {
        self.kind = kind; self.color = color; self.width = width; self.name = name
        self.equation = equation; self.rSquared = rSquared; self.forward = forward; self.backward = backward
    }

    /// The forecast, the flags and the label's default look, as they follow the type and its order or period in `c:trendline`.
    var tailXML: String {
        let reach = (forward > 0 ? "<c:forward val=\"\(ChartErrSpec.number(forward))\"/>" : "") + (backward > 0 ? "<c:backward val=\"\(ChartErrSpec.number(backward))\"/>" : "")
        let flags = "<c:dispRSqr val=\"\(rSquared ? 1 : 0)\"/><c:dispEq val=\"\(equation ? 1 : 0)\"/>"
        return reach + flags + (equation || rSquared ? Self.labelXML : "")
    }
    static let labelXML = "<c:trendlineLbl><c:layout/><c:numFmt formatCode=\"General\" sourceLinked=\"0\"/></c:trendlineLbl>"

    /// A fit: the line as a function, its equation as Excel words it, and its R-squared.
    struct Fit {
        var f: (Double) -> Double
        var equation: String
        var rSquared: Double
    }

    /// Excel's label: the equation, then the R-squared on a line of its own, as the flags ask; nil where there is nothing to show.
    func label(_ points: [(x: Double, y: Double)]) -> String? {
        guard equation || rSquared, let fit = fit(points) else { return nil }
        var lines: [String] = []
        if equation { lines.append(fit.equation) }
        if rSquared { lines.append("R² = " + Self.number(fit.rSquared, digits: 4, significant: false)) }
        return lines.joined(separator: "\n")
    }

    /// `v` to `digits` decimals with the trailing zeros dropped, as Excel's label reads (0.1667, 3.619, 2.6; Excel r4 prints), or to
    /// `digits` significant digits.
    static func number(_ v: Double, digits: Int = 4, significant: Bool = false) -> String {
        guard v.isFinite else { return "0" }
        if v == 0 { return "0" }
        let scale = significant ? pow(10, Double(digits - 1) - floor(log10(abs(v)))) : pow(10, Double(digits))
        let r = (v * scale).rounded() / scale
        return NumberFormat.display(.number(r == 0 ? 0 : r), "General", width: 255).text.trimmingWhitespace()
    }

    /// The fit over `points` (nil for a moving average, or where no fit can be made).
    func fit(_ points: [(x: Double, y: Double)]) -> Fit? {
        let pts = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard pts.count >= 2 else { return nil }
        let lo = pts.map(\.x).min()!, hi = pts.map(\.x).max()!
        guard hi > lo else { return nil }
        let ys = pts.map(\.y)
        // R-squared as Excel reports it: the squared correlation of the points with the fitted line's values. For a linear, logarithmic or
        // polynomial fit that is 1 - residuals / total; for an exponential or power one it is taken on the points' own values, not the
        // logs the line is fitted on (Excel r4: Sales' exponential 0.8805, where the log fit's own R-squared is 0.8454).
        func rsq(_ actual: [Double], _ predicted: [Double]) -> Double {
            let n = Double(actual.count)
            var sa = 0.0, sp = 0.0
            for (a, p) in zip(actual, predicted) { sa += a; sp += p }
            let ma = sa / n, mp = sp / n
            var cov = 0.0, va = 0.0, vp = 0.0
            for (a, p) in zip(actual, predicted) {
                cov += (a - ma) * (p - mp); va += (a - ma) * (a - ma); vp += (p - mp) * (p - mp)
            }
            if va == 0 { return 1 }
            return vp == 0 ? 0 : cov * cov / (va * vp)
        }
        // The terms of a sum, "y = " first: a coefficient that rounds to zero is not shown (Excel's cubic fit whose x³ rounds to 0 reads as a
        // quadratic), and a coefficient of 1 is not written before its x.
        func sum(_ terms: [(Double, String)]) -> String {
            var out = ""
            for (c, power) in terms {
                let n = Self.number(abs(c))
                if n == "0" { continue }
                let body = (n == "1" && !power.isEmpty ? "" : n) + power
                out += out.isEmpty ? (c < 0 ? "-" : "") + body : (c < 0 ? " - " : " + ") + body
            }
            return "y = " + (out.isEmpty ? "0" : out)
        }
        switch kind {
        case .linear:
            guard let (b0, b1) = Self.line(pts.map(\.x), ys) else { return nil }
            return Fit(f: { b0 + b1 * $0 }, equation: sum([(b1, "x"), (b0, "")]), rSquared: rsq(ys, pts.map { b0 + b1 * $0.x }))
        case .exponential:
            guard pts.allSatisfy({ $0.y > 0 }), let (b0, b1) = Self.line(pts.map(\.x), ys.map { log($0) }) else { return nil }
            let a = exp(b0)
            return Fit(f: { a * exp(b1 * $0) }, equation: "y = " + Self.number(a) + "e^" + Self.number(b1) + "x",
                       rSquared: rsq(ys, pts.map { a * exp(b1 * $0.x) }))
        case .logarithmic:
            guard pts.allSatisfy({ $0.x > 0 }), let (b0, b1) = Self.line(pts.map { log($0.x) }, ys) else { return nil }
            return Fit(f: { b0 + b1 * log($0) }, equation: sum([(b1, "ln(x)"), (b0, "")]), rSquared: rsq(ys, pts.map { b0 + b1 * log($0.x) }))
        case .power:
            guard pts.allSatisfy({ $0.x > 0 && $0.y > 0 }), let (b0, b1) = Self.line(pts.map { log($0.x) }, ys.map { log($0) }) else { return nil }
            let a = exp(b0)
            return Fit(f: { a * pow($0, b1) }, equation: "y = " + Self.number(a) + "x^" + Self.number(b1),
                       rSquared: rsq(ys, pts.map { a * pow($0.x, b1) }))
        case .polynomial(let k):
            guard pts.count > k, let c = Self.polynomial(pts, order: k) else { return nil }
            let mx = (lo + hi) / 2, sx = (hi - lo) / 2
            let f: (Double) -> Double = { x in c.reversed().reduce(0) { $0 * ((x - mx) / sx) + $1 } }
            // The same polynomial in powers of x: (x / sx - m)^i expanded.
            let m = mx / sx
            var raw = [Double](repeating: 0, count: k + 1)
            for i in 0 ... k {
                var binom = 1.0
                for j in 0 ... i {
                    if j > 0 { binom = binom * Double(i - j + 1) / Double(j) }
                    raw[j] += c[i] * binom * pow(-m, Double(i - j)) / pow(sx, Double(j))
                }
            }
            let sup = ["", "", "²", "³", "⁴", "⁵", "⁶"]
            let eq = sum(stride(from: k, through: 0, by: -1).map { (raw[$0], $0 == 0 ? "" : ($0 == 1 ? "x" : "x" + sup[$0])) })
            return Fit(f: f, equation: eq, rSquared: rsq(ys, pts.map { f($0.x) }))
        case .movingAverage:
            return nil
        }
    }

    /// Its legend entry: the file's name for it, else Excel's — the kind's short name, then the series' in brackets ("Expon. (Sales)",
    /// "Poly. (Cost)", "3 per. Mov. Avg. (Sales)").
    func legendName(series: String) -> String {
        if let name, !name.isEmpty { return name }
        let short: String
        switch kind {
        case .linear: short = "Linear"
        case .exponential: short = "Expon."
        case .logarithmic: short = "Log."
        case .power: short = "Power"
        case .polynomial: short = "Poly."
        case .movingAverage(let p): short = "\(p) per. Mov. Avg."
        }
        return "\(short) (\(series))"
    }

    /// The kind a `c:trendline` names (`c:trendlineType`, with `c:order` or `c:period`), nil for one this app does not know.
    static func kind(type: String, order: Int?, period: Int?) -> Kind? {
        switch type {
        case "linear": return .linear
        case "exp": return .exponential
        case "log": return .logarithmic
        case "power": return .power
        case "poly": return .polynomial(min(6, max(2, order ?? 2)))
        case "movingAvg": return .movingAverage(max(2, period ?? 2))
        default: return nil
        }
    }

    /// The line over `points` (x, y in data units): Excel's least-squares fit across the x range of the points, sampled where it
    /// bends; a moving average is the means of each run of `period` points, at the run's last x. Nil where it cannot be fitted
    /// (too few points, or a log, exponential or power fit over values that are not above zero).
    func curve(_ points: [(x: Double, y: Double)], steps: Int = 80) -> [(x: Double, y: Double)]? {
        let pts = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard pts.count >= 2 else { return nil }
        // (A forecast runs the line on past the points, or back before them.)
        let lo = pts.map(\.x).min()! - backward, hi = pts.map(\.x).max()! + forward
        func sample(_ f: (Double) -> Double) -> [(x: Double, y: Double)] {
            (0 ... steps).map { i in let x = lo + (hi - lo) * Double(i) / Double(steps); return (x, f(x)) }.filter { $0.y.isFinite }
        }
        switch kind {
        case .linear:
            guard let fit = fit(pts) else { return nil }
            return [(lo, fit.f(lo)), (hi, fit.f(hi))]
        case .exponential, .logarithmic, .power, .polynomial:
            guard let fit = fit(pts) else { return nil }
            return sample(fit.f)
        case .movingAverage(let period):
            guard period >= 2, pts.count > period else { return nil }
            // (No forecast: the points are the means of runs of the points, nothing beyond them.)
            return (period - 1 ..< pts.count).map { i in
                (pts[i].x, pts[(i - period + 1) ... i].map(\.y).reduce(0, +) / Double(period))
            }
        }
    }

    /// Least squares y = b0 + b1 x; nil where every x is the same.
    static func line(_ xs: [Double], _ ys: [Double]) -> (Double, Double)? {
        let n = Double(xs.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        var sxx = 0.0, sxy = 0.0
        for (x, y) in zip(xs, ys) { sxx += (x - mx) * (x - mx); sxy += (x - mx) * (y - my) }
        guard sxx > 0 else { return nil }
        let b1 = sxy / sxx
        return (my - b1 * mx, b1)
    }

    /// The coefficients (lowest power first) of the least-squares polynomial of `order` in u = (x - mid) / halfRange, by the normal
    /// equations solved with partial pivoting; nil where they are singular.
    static func polynomial(_ pts: [(x: Double, y: Double)], order: Int) -> [Double]? {
        let lo = pts.map(\.x).min()!, hi = pts.map(\.x).max()!
        let mx = (lo + hi) / 2, sx = (hi - lo) / 2
        guard sx > 0 else { return nil }
        let m = order + 1
        var a = [[Double]](repeating: [Double](repeating: 0, count: m + 1), count: m)
        for p in pts {
            let u = (p.x - mx) / sx
            var pw = [Double](repeating: 1, count: 2 * order + 1)
            for k in 1 ..< pw.count { pw[k] = pw[k - 1] * u }
            for r in 0 ..< m {
                for c in 0 ..< m { a[r][c] += pw[r + c] }
                a[r][m] += pw[r] * p.y
            }
        }
        for col in 0 ..< m {
            guard let piv = (col ..< m).max(by: { abs(a[$0][col]) < abs(a[$1][col]) }), abs(a[piv][col]) > 1e-12 else { return nil }
            a.swapAt(col, piv)
            for r in 0 ..< m where r != col {
                let f = a[r][col] / a[col][col]
                for c in col ... m { a[r][c] -= f * a[col][c] }
            }
        }
        return (0 ..< m).map { a[$0][m] / a[$0][$0] }
    }
}

extension Chart {
    /// Whether Chart Design may add a trendline: a column, line, area or scatter chart that is not stacked or percent (Excel offers
    /// none on the others).
    var supportsTrendlines: Bool {
        [.scatter, .line, .column, .area].contains(type) && !stacked && !percent
    }
}

extension Chart {
    /// The legend entries the trendlines add, after the series' own: (series index, name). A sheet chart's only.
    var trendLegendEntries: [(series: Int, name: String)] {
        guard onSheet, supportsTrendlines else { return [] }
        return series.enumerated().compactMap { j, s in s.trendline.map { (j, $0.legendName(series: s.name)) } }
    }
}
