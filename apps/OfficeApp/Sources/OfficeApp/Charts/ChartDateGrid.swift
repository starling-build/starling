// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation

extension Chart {
    /// Where a date axis' major gridlines stand among its categories, as an index (a date between two categories stands between their
    /// indexes): one for each major unit (a month, a year, so many days) from the first date, as far as the last. Excel draws them at the
    /// unit, not at every date, and spaces the points by their dates.
    func dateGridIndexes() -> [Double] {
        guard let unit = dateGridUnit, dateSerials.count > 1, let first = dateSerials.first else { return [] }
        let days = dateSerials
        let (y, m, d) = ExcelDate.ymd(first)
        var out: [Double] = []
        var k = 0
        while k < 400 {
            let at: Double
            switch unit {
            case "days": at = first + Double(k * dateGridStep)
            case "months": at = ExcelDate.serial(y, m + k * dateGridStep, d)
            default: at = ExcelDate.serial(y + k * dateGridStep, m, d)
            }
            guard let i = days.firstIndex(where: { $0 >= at }) else { break }
            out.append(i > 0 && days[i] > at ? Double(i - 1) + (at - days[i - 1]) / (days[i] - days[i - 1]) : Double(i))
            k += 1
        }
        return out
    }
}
