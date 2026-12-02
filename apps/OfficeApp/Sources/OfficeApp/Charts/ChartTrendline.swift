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
    /// The file's dash (`a:prstDash`), drawn as it names it; nil is a solid line.
    var dash: String? = nil
    /// The name the file gives it (`c:name`); nil is Excel's own, "Linear (Sales)".
    var name: String? = nil

    init(kind: Kind = .linear, color: Color? = nil, width: Double = 2.25, dash: String? = nil, name: String? = nil) {
        self.kind = kind; self.color = color; self.width = width; self.dash = dash; self.name = name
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
        let lo = pts.map(\.x).min()!, hi = pts.map(\.x).max()!
        func sample(_ f: (Double) -> Double) -> [(x: Double, y: Double)] {
            (0 ... steps).map { i in let x = lo + (hi - lo) * Double(i) / Double(steps); return (x, f(x)) }.filter { $0.y.isFinite }
        }
        switch kind {
        case .linear:
            guard hi > lo, let (b0, b1) = Self.line(pts.map(\.x), pts.map(\.y)) else { return nil }
            return [(lo, b0 + b1 * lo), (hi, b0 + b1 * hi)]
        case .exponential:
            guard hi > lo, pts.allSatisfy({ $0.y > 0 }), let (b0, b1) = Self.line(pts.map(\.x), pts.map { log($0.y) }) else { return nil }
            return sample { exp(b0 + b1 * $0) }
        case .logarithmic:
            guard hi > lo, pts.allSatisfy({ $0.x > 0 }), let (b0, b1) = Self.line(pts.map { log($0.x) }, pts.map(\.y)) else { return nil }
            return sample { b0 + b1 * log($0) }
        case .power:
            guard hi > lo, pts.allSatisfy({ $0.x > 0 && $0.y > 0 }), let (b0, b1) = Self.line(pts.map { log($0.x) }, pts.map { log($0.y) }) else { return nil }
            return sample { exp(b0) * pow($0, b1) }
        case .polynomial(let k):
            guard hi > lo, pts.count > k, let c = Self.polynomial(pts, order: k) else { return nil }
            let mx = (lo + hi) / 2, sx = (hi - lo) / 2
            return sample { x in
                let u = (x - mx) / sx
                return c.reversed().reduce(0) { $0 * u + $1 }
            }
        case .movingAverage(let period):
            guard period >= 2, pts.count > period else { return nil }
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
