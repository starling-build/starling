// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Error bars set in Chart Design: one rule (a fixed amount, a percentage of each value, or a multiple of the series' standard
// deviation / error) for every series of a chart, kept as a rule so the bars follow the cells when they change.

import Foundation
import Flutter

/// How an error bar's reach is found: `c:errValType` and its `c:val`.
struct ChartErrSpec: Equatable {
    enum Kind: String, CaseIterable {
        case fixedVal, percentage, stdDev, stdErr
        /// What Chart Design's menu calls it.
        var title: String {
            switch self {
            case .stdErr: return "Standard Error"
            case .percentage: return "Percentage (5%)"
            case .stdDev: return "Standard Deviation (1)"
            case .fixedVal: return "Fixed Value (1)"
            }
        }
        /// The amount the menu's entry sets.
        var amount: Double { self == .percentage ? 5 : 1 }
    }
    var kind: Kind
    var amount: Double
    /// `c:errBarType`: both, plus or minus.
    var type = "both"

    init(kind: Kind, amount: Double? = nil, type: String = "both") {
        self.kind = kind; self.amount = amount ?? kind.amount; self.type = type
    }

    /// The `c:errBars` element, `dir` the axis it runs along ("y", "x"; nil leaves `c:errDir` out, as a bar chart's).
    func xml(dir: String?) -> String {
        let d = dir.map { "<c:errDir val=\"\($0)\"/>" } ?? ""
        let v = kind == .stdErr ? "" : "<c:val val=\"\(Self.number(amount))\"/>"
        return "<c:errBars>\(d)<c:errBarType val=\"\(type)\"/><c:errValType val=\"\(kind.rawValue)\"/><c:noEndCap val=\"0\"/>\(v)\(Self.look)</c:errBars>"
    }
    /// Excel's own look for new bars: the text colour at 65%, a 0.75 pt line.
    static let look = "<c:spPr><a:ln w=\"9525\" cap=\"flat\"><a:solidFill><a:schemeClr val=\"tx1\"><a:lumMod val=\"65000\"/><a:lumOff val=\"35000\"/></a:schemeClr></a:solidFill><a:round/></a:ln></c:spPr>"
    static func number(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : String(v) }

    /// How far each point's bar reaches (one number for both sides), nil where the rule cannot be applied (a deviation of fewer than two points).
    static func reach(kind: String, amount: Double, values: [Double?]) -> [Double?]? {
        switch kind {
        case "percentage": return values.map { $0.map { abs($0) * amount / 100 } }
        case "stdDev", "stdErr":
            let nums = values.compactMap { $0 }
            guard nums.count > 1 else { return nil }
            let mean = nums.reduce(0, +) / Double(nums.count)
            let sd = (nums.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(nums.count - 1)).squareRoot()
            let d = kind == "stdDev" ? sd * amount : sd / Double(nums.count).squareRoot()
            return values.map { $0 == nil ? nil : d }
        default: return values.map { $0 == nil ? nil : amount }
        }
    }
}

extension ChartErrBars {
    /// This rule's bars over `values`. A standard deviation's are one span for every point, centred on the series' mean (as Excel draws them).
    static func make(_ spec: ChartErrSpec, values: [Double?]) -> ChartErrBars {
        let d = ChartErrSpec.reach(kind: spec.kind.rawValue, amount: spec.amount, values: values) ?? []
        if spec.kind == .stdDev, let reach = d.compactMap({ $0 }).first {
            let nums = values.compactMap { $0 }
            let mean = nums.reduce(0, +) / Double(nums.count)
            // (Plus only runs from the mean up to its end, minus only from the end down to the mean.)
            let span = ChartErrSpan(lo: spec.type == "plus" ? mean : mean - reach, hi: spec.type == "minus" ? mean : mean + reach)
            var eb = ChartErrBars(plus: [], minus: [], spans: values.map { $0 == nil ? nil : span })
            eb.spec = spec
            return eb
        }
        var eb = ChartErrBars(plus: spec.type == "minus" ? [] : d, minus: spec.type == "plus" ? [] : d)
        eb.spec = spec
        return eb
    }
}

extension Chart {
    /// Whether Chart Design may add error bars: the charts Excel offers them on, not stacked or percent.
    var supportsErrorBars: Bool {
        [.column, .bar, .line, .area, .scatter].contains(type) && !stacked && !percent
    }

    /// The rule on the chart's series now (the first's, where they differ).
    var errorBarSpec: ChartErrSpec? { series.first?.errBars?.spec }

    /// Puts `spec` on every series (nil takes the bars off); a scatter chart's has x bars as well as y, as Excel adds them.
    mutating func setErrorBars(_ spec: ChartErrSpec?) {
        for j in series.indices {
            series[j].errBars = spec.map { ChartErrBars(plus: [], minus: [], spec: $0) }
            series[j].xErrBars = type == .scatter ? spec.map { ChartErrBars(plus: [], minus: [], spec: $0) } : nil
        }
    }

    /// The bars of every series that has a rule, worked out over the series' values as they are now.
    mutating func refreshErrorBars() {
        for j in series.indices {
            if let spec = series[j].errBars?.spec {
                var eb = ChartErrBars.make(spec, values: series[j].values)
                eb.noCap = series[j].errBars?.noCap ?? false; eb.color = series[j].errBars?.color; eb.width = series[j].errBars?.width ?? 0.75
                series[j].errBars = eb
            }
            if let spec = series[j].xErrBars?.spec {
                var eb = ChartErrBars.make(spec, values: (0 ..< series[j].values.count).map { Optional(x(j, $0)) })
                eb.noCap = series[j].xErrBars?.noCap ?? false; eb.color = series[j].xErrBars?.color; eb.width = series[j].xErrBars?.width ?? 0.75
                series[j].xErrBars = eb
            }
        }
    }
}

/// Error bars set in Chart Design on a file's chart: the rule for every series, nil for none.
struct ChartErrEdit: Equatable {
    var spec: ChartErrSpec?
    /// Whether the chart is a scatter: its bars are written for x as well as y (the other charts' have no `c:errDir`).
    var scatter: Bool
}

extension ChartPartPatch {
    /// `edit`'s bars on every series of the chart (the ones there taken out first), after the series' points, labels and trendline and
    /// before its values.
    static func errorBars(_ xml: String, _ edit: ChartErrEdit) -> String {
        guard let g = _firstGroup(xml) else { return xml }
        var x = xml
        for r in g.sers.reversed() {
            var s = String(x[r])
            while let a = s.findRange(of: "<c:errBars>", in: s.startIndex ..< s.endIndex), let b = s.findRange(of: "</c:errBars>", in: a.upperBound ..< s.endIndex) {
                s.replaceSubrange(a.lowerBound ..< b.upperBound, with: "")
            }
            if let spec = edit.spec {
                let el = edit.scatter ? spec.xml(dir: "x") + spec.xml(dir: "y") : spec.xml(dir: nil)
                var at = s.endIndex
                for t in ["<c:cat>", "<c:val>", "<c:xVal>", "<c:yVal>", "<c:smooth", "<c:shape", "<c:bubbleSize>", "<c:extLst>"] {
                    if let q = s.findRange(of: t, in: s.startIndex ..< s.endIndex), q.lowerBound < at { at = q.lowerBound }
                }
                s.insert(contentsOf: el, at: at)
            }
            x.replaceSubrange(r, with: s)
        }
        return x
    }
}
