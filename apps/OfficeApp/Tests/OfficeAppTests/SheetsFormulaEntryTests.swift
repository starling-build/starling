// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import FlutterSwiftBridge
import Flutter
@testable import OfficeApp

/// X-CE-2: formula entry: the AutoSum menu, and array formulas entered with Ctrl+Shift+Enter.
final class SheetsFormulaEntryTests: XCTestCase {
    private func column() -> (WorkbookController, () -> String?) {
        let c = WorkbookController()
        for (a, v) in [("A1", "2"), ("A2", "4"), ("A3", "9"), ("B5", "1"), ("C5", "3")] { c.setInput(v, at: CellAddress(a)!) }
        var started: String?
        c.onCommand = { if case .startFormula(let f) = $0 { started = f } }
        return (c, { started })
    }

    func testAutoSumMenuOffersExcelsFiveAndMoreFunctions() {
        XCTAssertEqual(Ribbon.autoSumChoices.map(\.title), ["Sum", "Average", "Count Numbers", "Max", "Min"])
        XCTAssertEqual(Ribbon.autoSumChoices.map(\.function), ["SUM", "AVERAGE", "COUNT", "MAX", "MIN"])
    }

    func testAverageSumsTheNumbersAboveTheCell() {
        let (c, started) = column()
        c.select(CellAddress("A4")!)
        Ribbon._autoSum(c, function: "AVERAGE")
        XCTAssertEqual(started(), "=AVERAGE(A1:A3)")
    }

    func testMaxAndCountTakeTheNumbersToTheLeftWhenNoneAreAbove() {
        let (c, started) = column()
        c.select(CellAddress("D5")!)
        Ribbon._autoSum(c, function: "MAX")
        XCTAssertEqual(started(), "=MAX(B5:C5)")
        Ribbon._autoSum(c, function: "COUNT")
        XCTAssertEqual(started(), "=COUNT(B5:C5)")
    }

    func testMinWithNothingAroundOpensTheFunction() {
        let (c, started) = column()
        c.select(CellAddress("F10")!)
        Ribbon._autoSum(c, function: "MIN")
        XCTAssertEqual(started(), "=MIN(")
    }

    func testPlainAutoSumStaysSum() {
        let (c, started) = column()
        c.select(CellAddress("A4")!)
        Ribbon._autoSum(c)
        XCTAssertEqual(started(), "=SUM(A1:A3)")
    }
}
