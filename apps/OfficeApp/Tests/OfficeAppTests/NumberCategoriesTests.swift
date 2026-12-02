// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp

/// X-FM-2: the Number tab's categories write the codes Excel writes, and read them back.
final class NumberCategoriesTests: XCTestCase {
    private func spec(_ c: NumberCategory, decimals: Int = 2, thousands: Bool = false, negative: Int = 0, symbol: Int = 1,
                      type: Int = 0, locale: Int = 0) -> NumberSpec {
        NumberSpec(category: c, decimals: decimals, thousands: thousands, negative: negative, symbol: symbol, type: type, locale: locale)
    }

    /// The id the writer gives a code: Excel's built-in where there is one.
    private func builtinId(_ code: String) -> Int? { Xlsx.builtinFormats.first { $0.value == code }?.key }

    func testNumberUsesTheBuiltInIdsExcelUses() {
        XCTAssertEqual(builtinId(spec(.number, decimals: 0).code), 1)
        XCTAssertEqual(builtinId(spec(.number).code), 2)
        XCTAssertEqual(builtinId(spec(.number, decimals: 0, thousands: true).code), 3)
        XCTAssertEqual(builtinId(spec(.number, thousands: true).code), 4)
        XCTAssertEqual(builtinId(spec(.number, decimals: 0, thousands: true, negative: 2).code), 37)
        XCTAssertEqual(builtinId(spec(.number, decimals: 0, thousands: true, negative: 3).code), 38)
        XCTAssertEqual(builtinId(spec(.number, thousands: true, negative: 2).code), 39)
        XCTAssertEqual(builtinId(spec(.number, thousands: true, negative: 3).code), 40)
        XCTAssertEqual(builtinId(spec(.percentage, decimals: 0).code), 9)
        XCTAssertEqual(builtinId(spec(.percentage).code), 10)
        XCTAssertEqual(builtinId(spec(.scientific).code), 11)
        XCTAssertEqual(builtinId(spec(.text).code), 49)
        XCTAssertEqual(builtinId(spec(.fraction, type: 0).code), 12)
        XCTAssertEqual(builtinId(spec(.fraction, type: 1).code), 13)
        XCTAssertEqual(builtinId(spec(.date, type: 0).code), 14)
        XCTAssertEqual(builtinId(spec(.date, type: 6).code), 15)
        XCTAssertEqual(builtinId(spec(.date, type: 8).code), 17)
        XCTAssertEqual(builtinId(spec(.date, type: 12).code), 22)
        XCTAssertEqual(builtinId(spec(.accounting, decimals: 0, symbol: 0).code), 41)
        XCTAssertEqual(builtinId(spec(.accounting, decimals: 0).code), 42)
        XCTAssertEqual(builtinId(spec(.accounting, symbol: 0).code), 43)
        XCTAssertEqual(builtinId(spec(.accounting).code), 44)
    }

    func testCodesWithNoBuiltInAreExcelsOwnSpelling() {
        XCTAssertEqual(spec(.number, decimals: 1, negative: 1).code, "0.0;[Red]0.0")
        XCTAssertEqual(spec(.number, thousands: true, negative: 1).code, "#,##0.00;[Red]#,##0.00")
        XCTAssertEqual(spec(.number, decimals: 3, negative: 2).code, "0.000_);\\(0.000\\)")
        XCTAssertEqual(spec(.currency).code, "\"$\"#,##0.00")
        XCTAssertEqual(spec(.currency, decimals: 0, negative: 3).code, "\"$\"#,##0_);[Red]\\(\"$\"#,##0\\)")
        XCTAssertEqual(spec(.currency, negative: 1).code, "\"$\"#,##0.00;[Red]\"$\"#,##0.00")
        XCTAssertEqual(spec(.currency, symbol: 3).code, "[$£-809]#,##0.00")
        XCTAssertEqual(spec(.accounting, decimals: 1).code, "_(\"$\"* #,##0.0_);_(\"$\"* \\(#,##0.0\\);_(\"$\"* \"-\"?_);_(@_)")
        XCTAssertEqual(spec(.date, type: 5).code, "[$-409]d\\-mmm;@")
        XCTAssertEqual(spec(.date, type: 2).code, "m/d;@")
        XCTAssertEqual(spec(.date, type: 5, locale: 2).code, "[$-407]d\\-mmm;@")
        XCTAssertEqual(spec(.time, type: 2).code, "[$-409]h:mm\\ AM/PM;@")
        XCTAssertEqual(spec(.special, type: 1).code, "00000\\-0000")
        XCTAssertEqual(spec(.special, type: 2).code, "[<=9999999]###\\-####;\\(###\\)\\ ###\\-####")
        XCTAssertEqual(spec(.scientific, decimals: 0).code, "0E+00")
    }

    func testEveryChoiceReadsBackAsTheCategoryThatMadeIt() {
        var checked = 0
        func roundTrips(_ s: NumberSpec, file: StaticString = #filePath, line: UInt = #line) {
            guard let back = NumberSpec.detect(s.code) else { return XCTFail("\(s.code) is not recognised", file: file, line: line) }
            XCTAssertEqual(back.category, s.category, s.code, file: file, line: line)
            XCTAssertEqual(back.code, s.code, file: file, line: line)
            checked += 1
        }
        for d in 0 ... 5 {
            roundTrips(spec(.percentage, decimals: d)); roundTrips(spec(.scientific, decimals: d))
            for th in [false, true] { for n in 0 ..< 4 { roundTrips(spec(.number, decimals: d, thousands: th, negative: n)) } }
            for sym in 1 ..< NumberSpec.symbols.count { for n in 0 ..< 4 { roundTrips(spec(.currency, decimals: d, negative: n, symbol: sym)) } }
            for sym in 0 ..< NumberSpec.symbols.count { roundTrips(spec(.accounting, decimals: d, symbol: sym)) }
        }
        for t in 0 ..< NumberSpec.fractionTypes.count { roundTrips(spec(.fraction, type: t)) }
        for t in 0 ..< NumberSpec.specialTypes.count { roundTrips(spec(.special, type: t)) }
        for t in 0 ..< NumberSpec.dateTypes.count { for l in 0 ..< NumberSpec.locales.count { roundTrips(spec(.date, type: t, locale: l)) } }
        for t in 0 ..< NumberSpec.timeTypes.count { for l in 0 ..< NumberSpec.locales.count { roundTrips(spec(.time, type: t, locale: l)) } }
        XCTAssertGreaterThan(checked, 400)
    }

    func testAFileSpellingOfACodeFindsItsCategory() {
        XCTAssertEqual(NumberSpec.detect("General")?.category, .general)
        XCTAssertEqual(NumberSpec.detect("$#,##0.00")?.category, .currency)
        XCTAssertEqual(NumberSpec.detect("[$$-409]#,##0.00")?.category, .currency)
        XCTAssertEqual(NumberSpec.detect("#,##0.00_);\\(#,##0.00\\)")?.negative, 2)
        XCTAssertEqual(NumberSpec.detect("0.00%")?.decimals, 2)
        XCTAssertEqual(NumberSpec.detect("yyyy\\-mm\\-dd")?.category, .date)
        XCTAssertEqual(NumberSpec.detect("[$-409]mmmm\\ d\\,\\ yyyy;@")?.type, 10)
        XCTAssertEqual(NumberSpec.detect("[$-407]mmmm\\ d\\,\\ yyyy;@")?.locale, 2)
        XCTAssertEqual(NumberSpec.detect("[h]:mm:ss")?.category, .time)
        XCTAssertEqual(NumberSpec.detect("# ?/8")?.category, .fraction)
    }

    /// Excel for Windows' own save (the print box): a $ currency with no decimals or two and parentheses or red takes
    /// the built-in ids 5-8, and a custom fraction escapes its space (`#\ ?/2`) while 12 and 13 stay plain ids.
    func testCurrencyFormsAreBuiltinIds5To8AndFractionsEscapeTheSpace() {
        let ids: [(d: Int, neg: Int, id: Int)] = [(0, 2, 5), (0, 3, 6), (2, 2, 7), (2, 3, 8)]
        for e in ids {
            let code = NumberSpec(category: .currency, decimals: e.d, negative: e.neg, symbol: 1).code
            XCTAssertEqual(builtinId(code), e.id, code)
        }
        XCTAssertEqual(Xlsx.builtinFormats[5], "\"$\"#,##0_);\\(\"$\"#,##0\\)")
        XCTAssertEqual(NumberSpec.fractionTypes.map(\.code), ["# ?/?", "# ??/??", "#\\ ???/???", "#\\ ?/2", "#\\ ?/4",
                                                               "#\\ ?/8", "#\\ ??/16", "#\\ ?/10", "#\\ ??/100"])
        XCTAssertEqual([12, 13], NumberSpec.fractionTypes.prefix(2).compactMap { builtinId($0.code) })
        XCTAssertTrue(NumberSpec.fractionTypes.dropFirst(2).allSatisfy { builtinId($0.code) == nil })
        XCTAssertEqual(NumberSpec.detect("#\\ ?/2")?.type, 3)
        XCTAssertEqual(NumberFormat.display(.number(0.5), "#\\ ?/2", pads: false).text, " 1/2")
    }

    func testWhatNoCategoryMakesIsCustom() {
        XCTAssertNil(NumberSpec.detect("0.00\" kg\""))
        XCTAssertNil(NumberSpec.detect("#,##0.0;[Red](#,##0.0)"))
        XCTAssertNil(NumberSpec.detect("[$-411]d\\-mmm\\-yy;@;;"))
        XCTAssertNil(NumberSpec.detect("[$-123]d\\-mmm;@"))
    }

    func testTheSampleReadsAsExcelsDoes() {
        func show(_ s: NumberSpec, _ n: Double) -> String { NumberFormat.display(.number(n), s.code).text }
        XCTAssertEqual(show(spec(.number, thousands: true, negative: 2), -1234.1), "(1,234.10)")
        XCTAssertEqual(show(spec(.currency), 1234.1), "$1,234.10")
        XCTAssertEqual(show(spec(.currency, negative: 2), -1234.1), "($1,234.10)")
        XCTAssertEqual(show(spec(.percentage, decimals: 1), 0.256), "25.6%")
        XCTAssertEqual(show(spec(.date, type: 18), 40982), "2012-03-14")
        XCTAssertEqual(show(spec(.special, type: 0), 501), "00501")
        XCTAssertEqual(show(spec(.special, type: 3), 123456789), "123-45-6789")
        XCTAssertEqual(show(spec(.special, type: 2), 5551234), "555-1234")
        XCTAssertEqual(NumberFormat.display(.number(-5), "0;@").text, "-5", "a text-only second section is not the negative one")
    }

    func testTheBuiltInNegativeFormatsHaveExcelsPadding() {
        // 37-40 read as Excel's text, `_)` after a positive so it lines up with a negative's closing bracket.
        XCTAssertEqual(Xlsx.builtinFormats[39], "#,##0.00_);(#,##0.00)")
        XCTAssertEqual(NumberFormat.display(.number(1234.5), Xlsx.builtinFormats[39]!, pads: true).text.count,
                       NumberFormat.display(.number(-1234.5), Xlsx.builtinFormats[39]!, pads: true).text.count)
    }
}

/// X-FM-2: the Number tab itself: categories, options, the live sample and the code box kept in step.
final class NumberTabTests: XCTestCase {
    private func dialog(code: String = "General", sample: CellValue? = nil, _ applied: @escaping (CellFormatEdit) -> Void = { _ in }) -> WidgetTester {
        var st = CellStyle(); st.numberFormat = code
        let d = FormatCellsDialog(start: CellFormatEdit.Values(st), onApply: applied, onClose: {})
        d.sample = sample
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: d, title: "Test"), size: Size(1500, 900))
        addTeardownBlock { ui.replace(with: SizedBox(width: 1, height: 1)) }
        return ui
    }

    /// With UI_CHECK_DIR set, leaves a picture of the tab for each of a few categories, to look at.
    func testPicturesOfTheTab() throws {
        guard let dir = ProcessInfo.processInfo.environment["UI_CHECK_DIR"] else { return }
        for (cat, type) in [("Currency", -1), ("Number", -1), ("Date", 10), ("Custom", -1)] {
            let ui = dialog(code: "General", sample: .number(-1234.5))
            XCTAssertTrue(ui.tap(id: "fc-num-cat-\(cat)"))
            if type >= 0 { XCTAssertTrue(ui.tap(id: "fc-num-type-\(type)")) }
            try XCTUnwrap(ui.png()).write(to: URL(fileURLWithPath: dir + "/number-tab-\(cat).png"))
        }
    }

    func testPickingCurrencyAndItsOptionsWritesExcelsCode() {
        var got: CellFormatEdit?
        let ui = dialog { got = $0 }
        XCTAssertTrue(ui.tap(id: "fc-num-cat-Currency"))
        XCTAssertTrue(ui.tap(id: "fc-num-neg-2"))
        XCTAssertTrue(ui.tap(id: "fc-num-dec-less")); XCTAssertTrue(ui.tap(id: "fc-num-dec-less"))
        ui.press(.enter)
        XCTAssertEqual(got?.numberFormat, .set("\"$\"#,##0_);\\(\"$\"#,##0\\)"))
    }

    func testNumberOptionsReachTheBuiltInCode() {
        var got: CellFormatEdit?
        let ui = dialog { got = $0 }
        XCTAssertTrue(ui.tap(id: "fc-num-cat-Number"))
        XCTAssertTrue(ui.tap(id: "fc-num-thousands"))
        XCTAssertTrue(ui.tap(id: "fc-num-neg-3"))
        ui.press(.enter)
        XCTAssertEqual(got?.numberFormat, .set(Xlsx.builtinFormats[40]!))
    }

    func testTheSampleIsTheCellsValueInTheChosenFormat() {
        let ui = dialog(code: "General", sample: .number(-1234.5))
        XCTAssertTrue(ui.has(text: "-1234.5"))
        XCTAssertTrue(ui.tap(id: "fc-num-cat-Currency"))
        XCTAssertTrue(ui.tap(id: "fc-num-neg-2"))
        XCTAssertTrue(ui.has(text: "($1,234.50)"))
    }

    func testATypedCodeSelectsItsCategoryAndItsOptionsFollow() {
        var got: CellFormatEdit?
        let ui = dialog(code: "0.0") { got = $0 }
        // 0.0 is the Number category at one decimal place, so its options are on the page.
        XCTAssertTrue(ui.has(id: "fc-num-thousands"))
        XCTAssertTrue(ui.tap(id: "fc-num-dec-more"))
        ui.press(.enter)
        XCTAssertEqual(got?.numberFormat, .set("0.00"))
    }

    func testACodeNoCategoryMakesIsCustomAndAPickReplacesIt() {
        var got: CellFormatEdit?
        let ui = dialog(code: "0.0\" kg\"") { got = $0 }
        XCTAssertFalse(ui.has(id: "fc-num-thousands"))
        XCTAssertFalse(ui.has(id: "fc-num-dec-more"))
        XCTAssertTrue(ui.tap(id: "fc-num-cat-Percentage"))
        ui.press(.enter)
        XCTAssertEqual(got?.numberFormat, .set("0.00%"))
    }

    func testTypingIntoTheCodeBoxMovesTheListToTheMatchingCategory() {
        let ui = dialog(code: "0.0\" kg\"")
        XCTAssertFalse(ui.has(id: "fc-num-dec-more"))
        XCTAssertTrue(ui.tap(id: "fc-num-code"))
        // The last five characters off (" kg"), leaving 0.0
        for _ in 0 ..< 5 { ui.press(.backspace) }
        XCTAssertTrue(ui.has(id: "fc-num-dec-more"), "0.0 is a Number format")
        ui.type("\"x\"")   // 0.0"x" is no category's format
        XCTAssertFalse(ui.has(id: "fc-num-dec-more"))
    }

    func testPickingCustomKeepsItSelectedWhileTyping() {
        let ui = dialog(code: "0.0")
        XCTAssertTrue(ui.tap(id: "fc-num-cat-Custom"))
        XCTAssertFalse(ui.has(id: "fc-num-dec-more"))
        XCTAssertTrue(ui.tap(id: "fc-num-code"))
        ui.type("0")
        XCTAssertFalse(ui.has(id: "fc-num-dec-more"), "Custom stays")
    }

    func testDateTypeAndLocaleWriteTheTaggedCode() {
        var got: CellFormatEdit?
        let ui = dialog { got = $0 }
        XCTAssertTrue(ui.tap(id: "fc-num-cat-Date"))
        XCTAssertTrue(ui.tap(id: "fc-num-type-10"))
        ui.press(.enter)
        XCTAssertEqual(got?.numberFormat, .set("[$-409]mmmm\\ d\\,\\ yyyy;@"))
    }

    func testTheCodesSurviveASaveAsExcelsIds() throws {
        let c = WorkbookController()
        func put(_ at: String, _ spec: NumberSpec) {
            let a = CellAddress(at)!
            c.setInput("1234.5", at: a); c.select(a); c.formatCells(CellFormatEdit(numberFormat: .set(spec.code)))
        }
        put("A1", NumberSpec(category: .accounting))                     // 44
        put("A2", NumberSpec(category: .number, decimals: 2, thousands: true, negative: 3))   // 40
        put("A3", NumberSpec(category: .percentage, decimals: 0))        // 9
        put("A4", NumberSpec(category: .currency))                       // custom
        put("A5", NumberSpec(category: .date, type: 5))                  // custom, tagged
        let bytes = try Xlsx.write(c.book)
        let styles = String(decoding: try XCTUnwrap(Zip.read(bytes).first { $0.name == "xl/styles.xml" }).data, as: UTF8.self)
        for id in [44, 40, 9] { XCTAssertTrue(styles.containsSubstring("numFmtId=\"\(id)\""), "id \(id)") }
        XCTAssertTrue(styles.containsSubstring("formatCode=\"&quot;$&quot;#,##0.00\""))
        XCTAssertTrue(styles.containsSubstring("formatCode=\"[$-409]d\\-mmm;@\""))
        let c2 = WorkbookController(); c2.load(try Xlsx.read(bytes))
        XCTAssertEqual(c2.style(at: CellAddress("A1")!).numberFormat, Xlsx.builtinFormats[44])
        XCTAssertEqual(c2.style(at: CellAddress("A4")!).numberFormat, "\"$\"#,##0.00")
        XCTAssertEqual(c2.style(at: CellAddress("A5")!).numberFormat, "[$-409]d\\-mmm;@")
        if let dir = ProcessInfo.processInfo.environment["UI_CHECK_DIR"] {
            try bytes.write(to: URL(fileURLWithPath: dir + "/number-categories-xfm2.xlsx"))
            // One cell for every choice the tab offers, for the Excel check: B holds what the choice is, A the value in its format.
            let w = WorkbookController()
            var row = 1
            func add(_ what: String, _ s: NumberSpec, _ value: String) {
                let a = CellAddress("A\(row)")!, b = CellAddress("B\(row)")!
                w.setInput(value, at: a); w.setInput(what + "  " + s.code, at: b)
                w.select(a); w.formatCells(CellFormatEdit(numberFormat: .set(s.code))); row += 1
            }
            for th in [false, true] { for d in [0, 1, 2, 3] { for n in 0 ..< 4 {
                add("Number d\(d) thousands=\(th) neg\(n)", NumberSpec(category: .number, decimals: d, thousands: th, negative: n), "-1234.5678") } } }
            for sym in 1 ..< NumberSpec.symbols.count { for d in [0, 2] { for n in 0 ..< 4 {
                add("Currency \(NumberSpec.symbols[sym].label) d\(d) neg\(n)", NumberSpec(category: .currency, decimals: d, negative: n, symbol: sym), "-1234.5678") } } }
            for sym in 0 ..< NumberSpec.symbols.count { for d in [0, 2] {
                add("Accounting \(NumberSpec.symbols[sym].label) d\(d)", NumberSpec(category: .accounting, decimals: d, symbol: sym), "-1234.5678") } }
            for t in 0 ..< NumberSpec.dateTypes.count { for l in [0, 2] {
                add("Date type\(t) locale\(l)", NumberSpec(category: .date, type: t, locale: l), "40982.5631") } }
            for t in 0 ..< NumberSpec.timeTypes.count {
                add("Time type\(t)", NumberSpec(category: .time, type: t), "40982.5631") }
            for d in [0, 2] { add("Percentage d\(d)", NumberSpec(category: .percentage, decimals: d), "0.256"); add("Scientific d\(d)", NumberSpec(category: .scientific, decimals: d), "12345.678") }
            for t in 0 ..< NumberSpec.fractionTypes.count { add("Fraction type\(t)", NumberSpec(category: .fraction, type: t), "3.14159") }
            for t in 0 ..< NumberSpec.specialTypes.count { add("Special type\(t)", NumberSpec(category: .special, type: t), "5551234") }
            add("Text", NumberSpec(category: .text), "007")
            try Xlsx.write(w.book).write(to: URL(fileURLWithPath: dir + "/number-categories-all-xfm2.xlsx"))
        }
    }
}
