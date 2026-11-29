import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// U-TOUCH-1: on a touch-first device (an iPad) every target in the ribbon, the title row, the status bar, menus
/// and dialogs is at least 44 pt on both sides (Apple's minimum), laid out for fingers rather than scaled; under a
/// pointer nothing moves.
class TouchTargetTests: XCTestCase {
    static let minimum = DisplaySettings.touchTarget
    static let tabs = ["Home", "Insert", "Design", "Layout", "Transitions", "Animations", "Slide Show", "References", "Review", "View",
                       "Formulas", "Data"]

    override func setUp() { super.setUp(); SystemDisplay.update(DisplaySettings(touchFirst: true)) }
    override func tearDown() { SystemDisplay.resetForTesting(); super.tearDown() }

    func app(_ home: Widget, _ size: Size = Size(1366, 1024)) -> WidgetTester {
        let theme = OfficeAppearance.theme(.light)
        XCTAssertEqual(theme.minimumTouchTarget, Self.minimum, "a touch-first device's theme asks for touch targets")
        return WidgetTester(FluentApp(theme: theme, home: home, title: "Test"), size: size)
    }
    static func word() -> Widget { OfficeShell(initialPath: nil, startBlank: true) }
    static func slides() -> Widget { SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }) }
    static func sheets() -> Widget { SheetsShell(initialPath: nil, onSwitch: { _, _ in }) }

    /// The screen rectangles of the chrome: the title row, the ribbon (with its tabs) and the status bar. The
    /// document's own content (a sheet's cells, the page) is not chrome.
    func chrome(_ ui: WidgetTester) -> [Rect] {
        ui.elements().compactMap { e -> Rect? in
            guard e.widget is TitleRow || e.widget is Ribbon || e.widget is StatusBar || e.widget is StatusBarArea,
                  let b = e.findRenderObject() as? RenderBox, b.attached, b.hasSize else { return nil }
            let o = b.localToGlobal(Offset(0, 0))
            return Rect.fromLTWH(o.dx, o.dy, b.size.width, b.size.height)
        }
    }

    /// Every tappable thing too small for a finger, as "name WxH": the nodes assistive technology sees with a tap
    /// action, and the tap handlers with no node of their own (a bare GestureDetector).
    func small(_ ui: WidgetTester, inside areas: [Rect]? = nil) -> [String] {
        func inside(_ r: Rect) -> Bool {
            guard let areas else { return true }
            let c = Offset(r.left + r.width / 2, r.top + r.height / 2)
            return areas.contains { $0.contains(c) }
        }
        var out: [String] = []
        for n in ui.semantics() where n.canTap {
            guard let f = n.frame, f.width > 0, f.height > 0 else { continue }
            let r = Rect.fromLTWH(f.x, f.y, f.width, f.height)
            if inside(r), min(f.width, f.height) < Self.minimum - 0.01 { out.append("\(n.label) \(Int(f.width))x\(Int(f.height))") }
        }
        for e in ui.elements() {
            guard let g = e.widget as? GestureDetector, g.onTap != nil, let b = e.findRenderObject() as? RenderBox, b.attached, b.hasSize,
                  b.size.width > 0, b.size.height > 0 else { continue }
            let o = b.localToGlobal(Offset(0, 0))
            let r = Rect.fromLTWH(o.dx, o.dy, b.size.width, b.size.height)
            if inside(r), min(r.width, r.height) < Self.minimum - 0.01 { out.append("tap@\(Int(o.dx)),\(Int(o.dy)) \(Int(r.width))x\(Int(r.height))") }
        }
        return out
    }

    /// Each overflowing Row or Column, as "row|column by N at x,y: first text inside".
    func overflows(_ ui: WidgetTester) -> [String] {
        ui.overflowingFlexElements().compactMap { (e, f, overflow) -> String? in
            guard f.attached, f.hasSize else { return nil }
            var first = ""
            func visit(_ x: Element) { if first.isEmpty, let t = x.widget as? Text { first = t.data ?? "" }; if first.isEmpty { x.visitChildElements(visit) } }
            e.visitChildElements(visit)
            let o = f.localToGlobal(Offset(0, 0))
            return "\(f.direction == .horizontal ? "row" : "column") by \(Int(overflow.rounded(.up))) at \(Int(o.dx)),\(Int(o.dy)): \(first)"
        }
    }

    /// Every label cut short: a paragraph whose text does not fit its own box (clipped, faded or ellipsized), or a
    /// Flex that overflows. A label may wrap; it may not lose letters.
    func clipped(_ ui: WidgetTester, inside areas: [Rect]? = nil) -> [String] {
        var out: [String] = []
        for e in ui.elements() {
            guard let p = (e as? RenderObjectElement)?.renderObject as? RenderParagraph, p.attached, p.hasSize, !p.debugNeedsLayout else { continue }
            // A text field's own text scrolls inside it (a long reference, a typed value): that is not a cut label.
            if e.findAncestorWidgetOfExactType(FluentTextBox.self) != nil { continue }
            let o = p.localToGlobal(Offset(0, 0))
            if let areas, !areas.contains(where: { $0.contains(Offset(o.dx + p.size.width / 2, o.dy + p.size.height / 2)) }) { continue }
            let t = p.textSize
            if p.didExceedMaxLines || t.width > p.size.width + 0.5 || t.height > p.size.height + 0.5 {
                out.append("\"\(p.text.toPlainText())\" \(Int(t.width))x\(Int(t.height)) in \(Int(p.size.width))x\(Int(p.size.height))")
            }
        }
        return out
    }

    /// Every ribbon tab of one app: what is too small, by tab.
    func ribbonSweep(_ home: Widget, _ size: Size = Size(1366, 1024)) -> [String] {
        let ui = app(home, size)
        var bad: [String] = []
        var seen = 0
        for t in Self.tabs where ui.has(text: t) {
            ui.tap(text: t); ui.pump()
            seen += 1
            let areas = chrome(ui)
            XCTAssertGreaterThanOrEqual(areas.count, 3, "title row, ribbon and status bar")
            bad += small(ui, inside: areas).map { "\(t): \($0)" }
            bad += clipped(ui, inside: areas).map { "\(t): clipped \($0)" }
            bad += overflows(ui).map { "\(t): overflows \($0)" }
        }
        XCTAssertGreaterThan(seen, 5, "the sweep must open the tabs")
        return Array(Set(bad)).sorted()
    }

    func testWordRibbonIsTouchSized() { XCTAssertEqual(ribbonSweep(Self.word()), []) }
    func testSlidesRibbonIsTouchSized() { XCTAssertEqual(ribbonSweep(Self.slides()), []) }
    func testSheetsRibbonIsTouchSized() { XCTAssertEqual(ribbonSweep(Self.sheets()), []) }

    /// Portrait, and Split View's half screen: the wider touch groups fold into popups and the ribbon scrolls.
    func testNarrowIPadWidthsStayTouchSized() {
        XCTAssertEqual(ribbonSweep(Self.word(), Size(1024, 1366)), [])
        XCTAssertEqual(ribbonSweep(Self.sheets(), Size(694, 1024)), [])
        XCTAssertEqual(ribbonSweep(Self.slides(), Size(694, 1024)), [])
    }

    /// Opens every ribbon menu of one app, tab by tab: what each menu shows that is too small for a finger.
    func menuSweep(_ home: Widget, _ size: Size = Size(1366, 1024)) -> (bad: [String], opened: Int) {
        let ui = app(home, size)
        var bad: Set<String> = []
        var opened = 0
        for t in Self.tabs where ui.has(text: t) {
            ui.tap(text: t); ui.pump()
            let ribbon = chrome(ui)
            let buttons = ui.elements().compactMap { e -> (String, Offset)? in
                guard let w = e.widget as? FlatButton, w.menu != nil, w.enabled, let b = e.findRenderObject() as? RenderBox, b.attached, b.hasSize else { return nil }
                let o = b.localToGlobal(Offset(b.size.width / 2, b.size.height / 2))
                return ribbon.contains { $0.contains(o) } ? (w.name ?? w.tip ?? "?", o) : nil
            }
            let before = Set(small(ui)), beforeClipped = Set(clipped(ui))
            for (name, at) in buttons {
                ui.tap(at: at); ui.pump()
                opened += 1
                for s in small(ui) where !before.contains(s) { bad.insert("\(t) > \(name): \(s)") }
                for s in clipped(ui) where !beforeClipped.contains(s) { bad.insert("\(t) > \(name): clipped \(s)") }
                ui.press(.escape); ui.pump()
            }
        }
        return (bad.sorted(), opened)
    }

    func testWordMenusAreTouchSized() { let r = menuSweep(Self.word()); XCTAssertGreaterThan(r.opened, 3); XCTAssertEqual(r.bad, []) }
    func testSlidesMenusAreTouchSized() { let r = menuSweep(Self.slides()); XCTAssertGreaterThan(r.opened, 3); XCTAssertEqual(r.bad, []) }
    func testSheetsMenusAreTouchSized() { let r = menuSweep(Self.sheets()); XCTAssertGreaterThan(r.opened, 3); XCTAssertEqual(r.bad, []) }

    /// The screen rectangles of the open dialogs (each dialog's own keyboard region).
    func dialogs(_ ui: WidgetTester) -> [Rect] {
        ui.elements().compactMap { e -> Rect? in
            guard let k = e.widget as? KeyboardRegion, k.name == "dialog", let b = e.findRenderObject() as? RenderBox, b.attached, b.hasSize else { return nil }
            let o = b.localToGlobal(Offset(0, 0))
            return Rect.fromLTWH(o.dx, o.dy, b.size.width, b.size.height)
        }
    }

    /// Opens one dialog after another: what each shows that is too small for a finger, and any overflow.
    func dialogSweep(_ ui: WidgetTester, _ opens: [(String, () -> Void)]) -> [String] {
        var bad: [String] = []
        for (name, open) in opens {
            open(); ui.pump()
            let areas = dialogs(ui)
            guard !areas.isEmpty else { bad.append("\(name): did not open"); continue }
            bad += small(ui, inside: areas).map { "\(name): \($0)" }
            bad += clipped(ui, inside: areas).map { "\(name): clipped \($0)" }
            bad += overflows(ui).map { "\(name): overflows \($0)" }
            for _ in 0 ..< 3 where !dialogs(ui).isEmpty { ui.press(.escape); ui.pump() }
        }
        return bad
    }

    func testWordDialogsAreTouchSized() {
        let ui = app(Self.word())
        let s = ui.state(OfficeShellState.self)!.session
        s.controller.insertText("touch"); s.controller.selectAll()
        let opens: [(String, () -> Void)] = [
            ("Font", { s.onFontDialog?() }), ("Paragraph", { s.onParagraphDialog?() }), ("Language", { s.onLanguageDialog?() }),
            ("Page Setup", { s.onPageSetupDialog?() }), ("Columns", { s.onColumnsDialog?() }), ("Insert Table", { s.onInsertTableDialog?() }),
            ("Symbol", { s.onSymbolDialog?() }), ("Date and Time", { s.onDateTimeDialog?() }),
            ("Bookmark", { s.onBookmarkDialog?() }), ("Watermark", { s.onWatermarkDialog?() }), ("Drop Cap", { s.onDropCapDialog?() }),
            ("Line Numbers", { s.onLineNumbersDialog?() }), ("Borders and Shading", { s.onBordersShadingDialog?() }),
            ("Page Borders", { s.onPageBordersDialog?() }), ("Caption", { s.onCaptionDialog?() }), ("Properties", { s.onPropertiesDialog?() }),
        ]
        XCTAssertEqual(dialogSweep(ui, opens), [])
    }

    func testInsertSlicersIsTouchSized() throws {
        let ui = app(Self.sheets())
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        wb.load(try Xlsx.read(try SheetsTableTests.tableFixture()))
        wb.select(CellAddress("E5")!); ui.pump()
        XCTAssertEqual(dialogSweep(ui, [("Insert Slicers", { wb.onCommand?(.insertSlicer) })]), [])
    }

    func testSlidesDialogsAreTouchSized() throws {
        let ui = app(Self.slides())
        let st = try XCTUnwrap(ui.state(SlidesShellState.self))
        let s = st.session, deck = try XCTUnwrap(s.deck)
        let shape = deck.addShape(ShapePreset(rawValue: "rect")); shape.frame = Rect.fromLTWH(300, 200, 300, 200)
        func pick() { deck.selectShapes([shape]); ui.pump() }
        pick()
        let opens: [(String, () -> Void)] = [
            ("Header and Footer", { s.onHeaderFooter?() }), ("Slide Size", { s.onSlideSize?(nil) }),
            ("More Colors", { pick(); s.onMoreColors?() }), ("More Shape Colors", { pick(); s.onMoreShapeColor?(false) }),
            ("Hyperlink", { pick(); s.onLink?() }), ("Action", { pick(); s.onAction?() }),
            ("Grid and Guides", { s.onGridDialog?() }), ("Zoom", { s.onZoomDialog?() }),
            ("Alt Text", { pick(); s.onAltText?() }), ("Text Options", { pick(); s.onTextOptions?() }),
            ("Set Up Show", { s.onSetUpShow?() }), ("Custom Shows", { s.onCustomShows?() }),
            ("Find", { s.onFind?(true) }), ("Shortcuts", { s.onShortcuts?() }), ("Print", { s.onPrint?() }),
            ("Add Section", { s.onSectionName?(false) }),
        ]
        XCTAssertEqual(dialogSweep(ui, opens), [])
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!
        _ = deck.addPicture(ImageAttachment(data: png, width: 200, height: 150, name: "p.png", naturalWidth: 900, naturalHeight: 675),
                            naturalSize: Size(200, 150))
        ui.pump()
        XCTAssertEqual(dialogSweep(ui, [("Compress Pictures", { s.onCompressPictures?() })]), [])
    }

    func testSheetsDialogsAreTouchSized() throws {
        let ui = app(Self.sheets())
        let wb = try XCTUnwrap(ui.state(SheetsShellState.self)).wb
        wb.load(try Xlsx.read(try SheetsTableTests.tableFixture()))
        func at(_ a: String) { wb.select(CellAddress(a)!); ui.pump() }
        at("E5")
        let commands: [(String, SheetCommand)] = [
            ("Insert Cells", .cellsDialog(insert: true)), ("Delete Cells", .cellsDialog(insert: false)),
            ("Row Height", .sizeDialog(.rowHeight)), ("Column Width", .sizeDialog(.columnWidth)),
            ("Conditional Format", .conditionalFormat), ("Manage Rules", .conditionalRules), ("Data Validation", .dataValidation),
            ("Consolidate", .consolidate), ("Series", .fillSeries), ("Go To Special", .goToSpecial), ("Scenarios", .scenarioManager),
            ("Goal Seek", .goalSeek), ("Insert Function", .insertFunction),
            ("Remove Duplicates", .removeDuplicates), ("Subtotal", .subtotal),
            ("Sort", .sortDialog), ("PivotTable", .insertPivotTable), ("Insert Slicers", .insertSlicer),
            ("Table", .tableDialog), ("Name Manager", .nameManager), ("Create Names", .createNames),
            ("Format Cells 0", .formatCells(tab: 0)), ("Format Cells 1", .formatCells(tab: 1)), ("Format Cells 2", .formatCells(tab: 2)),
            ("Format Cells 3", .formatCells(tab: 3)), ("Format Cells 4", .formatCells(tab: 4)), ("Format Cells 5", .formatCells(tab: 5)),
            ("More Colors", .moreColors(fill: true)), ("More Line Colors", .moreLineColor),
            ("Protect Sheet", .protectSheetDialog), ("Protect Workbook", .protectWorkbookDialog), ("Page Setup", .pageSetup),
            ("Sparklines", .sparklineDialog(nil)), ("Symbol", .symbol), ("Paste Special", .pasteSpecial),
        ]
        var opens = commands.map { c in (c.0, { at("E5"); wb.onCommand?(c.1) }) }
        func range(_ r: String, _ c: SheetCommand) -> () -> Void { { wb.select(range: CellRange(r)!); ui.pump(); wb.onCommand?(c) } }
        opens += [("Data Table", range("D3:F6", .dataTable)), ("Text to Columns", range("D4:D8", .textToColumns)),
                  ("Stock chart", range("D3:H10", .chartForm(.stock(ohlc: true)))), ("Bubble chart", range("D3:F10", .chartForm(.bubble)))]
        XCTAssertEqual(dialogSweep(ui, opens), [])
        // A chart's own dialogs.
        wb.select(range: CellRange("D3:F10")!); ui.pump()
        XCTAssertTrue(wb.insertChart(.column)); ui.pump()
        let chart = wb.sheet.drawings.count - 1
        let charts: [(String, SheetCommand)] = [("Chart Titles", .chartTitles(chart)), ("Chart Series", .chartSeries(chart)),
            ("Chart Colors", .chartColors(chart)), ("Chart Axis", .chartAxis(chart)), ("Chart Labels", .chartLabels(chart)), ("Alt Text", .altText)]
        XCTAssertEqual(dialogSweep(ui, charts.map { c in (c.0, { wb.onCommand?(c.1) }) }), [])
        // A book that links to others.
        wb.load(try Xlsx.read(try SheetsEditLinksTests.linked())); ui.pump()
        XCTAssertEqual(dialogSweep(ui, [("Edit Links", { wb.onCommand?(.editLinks) })]), [])
    }

    /// The sweep sees small targets where there are some: under a pointer the ribbon keeps the desktop's density.
    func testThePointerRibbonKeepsItsDensity() {
        SystemDisplay.resetForTesting()
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: Self.word(), title: "Test"), size: Size(1366, 1024))
        XCTAssertEqual(OfficeAppearance.theme(.light).minimumTouchTarget, 0)
        XCTAssertGreaterThan(small(ui, inside: chrome(ui)).count, 20)
    }

    /// The selected shape's handles: square hit boxes (the drawn dot sits in the middle), by side.
    func slideHandles(touch: Bool) throws -> [Double] {
        if !touch { SystemDisplay.resetForTesting() }
        let deck = DeckController()
        let shape = deck.addShape(ShapePreset(rawValue: "rect")); shape.frame = Rect.fromLTWH(300, 200, 300, 200)
        deck.selectShapes([shape])   // (selected before the canvas is built: a tap would be a finger's, and touch the canvas)
        let canvas = SlideCanvas(deck: deck, cache: SlideTextCache(), active: nil, onEdit: { _ in },
                                 onShortcut: { _, _ in false }, modifiers: { [] }, spellChecker: nil)
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: canvas, title: "Test"), size: Size(1366, 1024))
        for _ in 0 ..< 3 { ui.pump(); for cb in FrameCallbackScheduler.shared.takePostFrameCallbacks() { cb(.zero) } }
        var sides: [Double] = []
        for e in ui.elements() {
            guard let l = e.widget as? Listener, l.onPointerDown != nil, l.behavior == .opaque,
                  l.child is MouseRegion, let b = e.findRenderObject() as? RenderBox, b.attached, b.hasSize,
                  b.size.width == b.size.height else { continue }
            sides.append(b.size.width)
        }
        return sides
    }

    func testSlideSelectionHandlesAreFingerSized() throws {
        let touch = try slideHandles(touch: true)
        XCTAssertGreaterThanOrEqual(touch.count, 8, "the eight frame handles: \(touch)")
        XCTAssertTrue(touch.allSatisfy { $0 >= Self.minimum - 0.01 }, "\(touch)")
        let pointer = try slideHandles(touch: false)
        XCTAssertGreaterThanOrEqual(pointer.count, 8)
        XCTAssertTrue(pointer.allSatisfy { $0 < 20 }, "the Mac keeps its small handles: \(pointer)")
    }
}

/// The same sweeps with the iPad's text size at 1.5x (Dynamic Type's larger sizes): the chrome grows with its
/// labels, keeps 44 pt targets, and cuts no label short.
final class LargeTextTouchTests: TouchTargetTests {
    override func setUp() { super.setUp(); SystemDisplay.update(DisplaySettings(textScale: 1.5, touchFirst: true)) }

    /// The sweeps above run here at 1.5x (Linux finds inherited tests only in a class that declares one itself).
    func testTheChromeTextIsLarger() {
        XCTAssertEqual(OfficeAppearance.theme(.light).typography.body?.fontSize ?? 0, 13 * 1.5, accuracy: 0.01)
    }
}
