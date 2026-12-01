import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// U-KEY-1: everything can be reached and used without a mouse: Tab and Shift+Tab, F6 between regions, Enter or Space to
/// press, Esc to go back. The sweep tabs through every dialog and every ribbon tab and checks nothing is left out.
final class KeyboardTraversalTests: XCTestCase {
    override func setUp() { KeyboardTraversal.shared.reset() }
    override func tearDown() { KeyboardTraversal.shared.reset() }

    private func app(_ home: Widget) -> WidgetTester {
        WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: home, title: "Test"), size: Size(1280, 800))
    }

    /// Buttons on screen the keyboard should reach: enabled ribbon buttons and enabled fluent buttons.
    private func buttonsOnScreen(_ ui: WidgetTester) -> Int {
        var n = 0
        for e in ui.elements() {
            if let b = e.widget as? FlatButton, b.enabled { n += 1 }
            else if let h = e.widget as? HoverButton, h.keyStop, h.onPressed != nil || h.forceEnabled { n += 1 }
            else if e.widget is FluentTextBox { n += 1 }
        }
        return n
    }

    /// Tabs round the whole list once; returns how many different controls the ring visited.
    private func tabAround(_ ui: WidgetTester, limit: Int = 400) -> Int {
        var seen: [ObjectIdentifier] = []
        for _ in 0..<limit {
            ui.press(.tab)
            guard let f = KeyboardTraversal.shared.focused else { break }
            let id = ObjectIdentifier(f)
            if seen.contains(id) { break }
            seen.append(id)
        }
        return seen.count
    }

    private func dialog(_ log: @escaping (String) -> Void = { _ in }) -> WidgetTester {
        app(DialogShell(title: "Page Setup",
                        tabs: [DialogTab(title: "Margins", page: Button(onPressed: { log("page") }, child: Text("Reset"))),
                               DialogTab(title: "Paper", page: Text("paper"))],
                        okEnabled: true, onOK: { log("ok") }, onCancel: { log("cancel") }))
    }

    func testTabVisitsEveryControlOfADialogAndWrapsRound() {
        let ui = dialog()
        let on = buttonsOnScreen(ui)
        XCTAssertGreaterThanOrEqual(on, 5)   // two tabs, Reset, OK, Cancel
        XCTAssertEqual(tabAround(ui), on)
    }

    func testShiftTabGoesBackAndEnterOrSpacePresses() {
        var log: [String] = []
        let ui = dialog { log.append($0) }
        ui.press(.tab)                                   // first: the "Margins" tab
        ui.press(.tab, shift: true)                      // wraps to the last: Cancel
        ui.press(.space)
        XCTAssertEqual(log, ["cancel"])
        ui.press(.tab)                                   // wraps to the first again
        ui.press(.tab); ui.press(.tab)                   // Paper, Reset
        ui.press(.enter)
        XCTAssertEqual(log, ["cancel", "page"])          // Enter on a focused control presses it, it is not OK
    }

    func testEscapeFirstDropsTheRingThenCancels() {
        var log: [String] = []
        let ui = dialog { log.append($0) }
        ui.press(.tab)
        XCTAssertNotNil(KeyboardTraversal.shared.focused)
        ui.press(.escape)
        XCTAssertNil(KeyboardTraversal.shared.focused)
        XCTAssertEqual(log, [])
        ui.press(.escape)
        XCTAssertEqual(log, ["cancel"])
    }

    func testTheTabShowsWhichPageIsOpenThroughTheKeyboard() {
        let ui = dialog()
        ui.press(.tab); ui.press(.tab)                   // Paper tab
        ui.press(.enter)
        XCTAssertEqual(ui.state(DialogShellState.self)?.selectedTab, 1)
    }

    /// The ribbon tab strip (and File) must be reachable without a mouse: Tab to a tab title, Enter opens its page.
    func testRibbonTabsAndFileAreReachableByKeyboard() {
        KeyboardTraversal.shared.reset()
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        ui.pump()
        let before = KeyboardTraversal.shared.reachable().count
        var homeButtons = 0
        for e in ui.elements() { if let h = e.widget as? HoverButton, h.semanticLabel == "File" || h.semanticLabel == "Insert" { homeButtons += 1 } }
        XCTAssertEqual(homeButtons, 2, "File and Insert are real buttons")
        var visitedInsert = false
        ui.press(.f6)                                    // the ring goes to the first region
        while KeyboardTraversal.shared.focused?.region != "ribbon", KeyboardTraversal.shared.regions().count > 1 {
            ui.press(.f6)
            if KeyboardTraversal.shared.focused?.region == "window" && KeyboardTraversal.shared.regions().first != "window" { break }
        }
        for _ in 0..<6 {
            guard let f = KeyboardTraversal.shared.focused, let at = f.origin() else { break }
            if at.dy < 60, at.dx > 100, ui.has(text: "Clipboard") {
                ui.press(.enter)
                if !ui.has(text: "Clipboard") { visitedInsert = true; break }
            }
            ui.press(.tab)
        }
        XCTAssertTrue(visitedInsert, "Tab and Enter on a tab title must leave the Home page")
        ui.dispose()
    }

    /// Alt shows a letter over each tab; pressing a tab's letter opens that page and gives its commands letters.
    func testAltKeyTipsOpenATabThenACommand() {
        KeyboardTraversal.shared.reset()
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        ui.pump()
        XCTAssertFalse(KeyboardTraversal.shared.tipsOn)
        ui.press(.alt)
        XCTAssertTrue(KeyboardTraversal.shared.tipsOn, "tapping Alt turns the key tips on")
        let tabs = KeyboardTraversal.shared.tipCodes()
        XCTAssertGreaterThanOrEqual(tabs.count, 5, "every tab title has a tip")
        XCTAssertEqual(Set(tabs.map { $0.code }).count, tabs.count, "tips are unique")
        guard let insert = tabs.first(where: { $0.stop.label() == "Insert" }) else { return XCTFail("no tip for Insert") }
        XCTAssertTrue(ui.has(text: "Clipboard"))
        ui.type(insert.code)
        ui.pump()
        XCTAssertTrue(KeyboardTraversal.shared.tipsOn, "after a tab letter the commands get tips")
        XCTAssertFalse(ui.has(text: "Clipboard"), "the Insert page is open")
        let commands = KeyboardTraversal.shared.tipCodes()
        XCTAssertGreaterThanOrEqual(commands.count, 3)
        XCTAssertEqual(Set(commands.map { $0.code }).count, commands.count, "command tips are unique")
        ui.press(.escape)
        XCTAssertTrue(KeyboardTraversal.shared.tipsOn, "Esc on the commands goes back to the tab letters")
        ui.press(.escape)
        XCTAssertFalse(KeyboardTraversal.shared.tipsOn, "Esc on the tab letters turns the tips off")
        ui.dispose()
    }

    /// U-KEY-2: as in Word, a command whose letter opens a menu puts letters on the menu's items; Esc steps back one level
    /// at a time (menu, then the page's commands, then the tab letters, then off). The Mac's Option key (Flutter's
    /// Alt Left, which the macOS embedder sends for Option) turns them on like Alt.
    func testKeyTipsGoIntoAMenuAndEscStepsBack() {
        KeyboardTraversal.shared.reset()
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        ui.pump()
        let kt = KeyboardTraversal.shared
        for type in [KeyEventType.down, .up] {
            _ = FocusManager.instance.dispatchKeyData(KeyData(timeStamp: 0, type: type, physical: 0, logical: 0x2_0000_0104, character: nil, synthesized: false))
        }
        ui.pump()
        XCTAssertTrue(kt.tipsOn, "a clean tap of Option (Alt Left) turns the key tips on")
        guard let home = kt.tipCodes().first(where: { $0.stop.label() == "Home" }) else { return XCTFail("no tip for Home") }
        ui.type(home.code)
        guard let cc = kt.tipCodes().first(where: { $0.stop.label() == "Change Case" }) else { return XCTFail("no tip for Change Case") }
        ui.type(cc.code)
        ui.pump(); ui.pump()
        XCTAssertTrue(kt.tipsOn, "a command that opens a menu keeps the tips on")
        let items = kt.tipCodes()
        XCTAssertTrue(items.allSatisfy { $0.stop.modal }, "only the menu's items have letters while it is open")
        XCTAssertTrue(items.contains { $0.stop.label() == "UPPERCASE" }, "every menu item has a letter: \(items.map { $0.stop.label() ?? "" })")
        XCTAssertEqual(Set(items.map { $0.code }).count, items.count, "menu tips are unique")
        XCTAssertTrue(ui.has(text: "UPPERCASE"))
        let drawn = ui.elements().filter { e in (e.widget as? KeyTipLayer)?.modal == true }
        XCTAssertEqual(drawn.count, 1, "the menu has its own tip layer, above the ribbon")
        let badges = ui.elements().compactMap { ($0.widget as? Text)?.data }
        for (_, code) in items { XCTAssertTrue(badges.contains(code), "the menu shows the letter \(code)") }
        ui.press(.escape); ui.pump()
        XCTAssertFalse(ui.has(text: "UPPERCASE"), "Esc closes the menu")
        XCTAssertTrue(kt.tipsOn, "and the tips stay on")
        XCTAssertTrue(kt.tipCodes().contains { $0.stop.label() == "Change Case" }, "the page's command letters come back")
        ui.press(.escape)
        XCTAssertTrue(kt.tipsOn)
        XCTAssertTrue(kt.tipCodes().contains { $0.stop.label() == "Insert" }, "Esc on the commands goes back to the tab letters")
        ui.press(.escape)
        XCTAssertFalse(kt.tipsOn, "Esc on the tab letters turns the tips off")

        // A menu item's letter runs it and ends the tips.
        ui.press(.alt)
        ui.type(home.code)
        guard let cc2 = kt.tipCodes().first(where: { $0.stop.label() == "Change Case" }) else { return XCTFail("no tip for Change Case") }
        ui.type(cc2.code)
        ui.pump(); ui.pump()
        guard let upper = kt.tipCodes().first(where: { $0.stop.label() == "UPPERCASE" }) else { return XCTFail("no tip for UPPERCASE") }
        ui.type(upper.code)
        ui.pump()
        XCTAssertFalse(kt.tipsOn, "choosing a menu item ends the tips")
        XCTAssertFalse(ui.has(text: "UPPERCASE"), "and closes the menu")

        // A command that opens no menu ends the tips after it runs.
        ui.press(.alt)
        ui.type(home.code)
        guard let bold = kt.tipCodes().first(where: { ($0.stop.label() ?? "").hasPrefix("Bold") }) else { return XCTFail("no tip for Bold") }
        ui.type(bold.code)
        ui.pump(); ui.pump()
        XCTAssertFalse(kt.tipsOn, "a plain command ends the tips")
        ui.dispose()
    }

    /// Every ribbon control must have a name (tooltip or caption) so it gets an Alt key tip.
    func testArrowKeysMoveASliderTheRingIsOn() {
        var value = 100.0
        let ui = app(SizedBox(width: 200, height: 40, child: Slider(value: 100, onChanged: { value = $0 }, min: 50, max: 300, label: "Zoom")))
        ui.press(.f6)
        XCTAssertEqual(KeyboardTraversal.shared.focused?.label(), "Zoom")
        ui.press(.right)
        XCTAssertEqual(value, 112.5, accuracy: 0.01)
        ui.press(.left); ui.press(.left)
        XCTAssertEqual(value, 87.5, accuracy: 0.01)
    }

    func testF6ReachesTheDocumentPageAndTheEditorKeepsTheKeys() {
        let makers: [(String, () -> WidgetTester)] = [
            ("Writer", { self.app(OfficeShell(initialPath: nil, startBlank: true)) }),
            ("Slides", { self.app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in })) }),
            ("Sheets", { self.app(SheetsShell(initialPath: nil, onSwitch: { _, _ in })) }),
        ]
        for (name, make) in makers {
            let ui = make()
            XCTAssertTrue(KeyboardTraversal.shared.regions().contains("page"), "\(name): the page is a region")
            for _ in 0..<5 where KeyboardTraversal.shared.focused != nil || FocusManager.instance.focusedNode == nil { ui.press(.f6) }
            ui.press(.f6); ui.press(.f6)   // round the regions back to the page at most once more
            var onPage = false
            for _ in 0..<5 { ui.press(.f6); if KeyboardTraversal.shared.focused == nil { onPage = true; break } }
            XCTAssertTrue(onPage, "\(name): F6 reaches the page and the ring steps aside")
            XCTAssertNotNil(FocusManager.instance.focusedNode, "\(name): the editor holds the keys")
        }
    }

    func testContextualAndEveryOtherRibbonTabHasNamedControls() {
        for tab in RibbonTab.allCases {
            let session = OfficeSession()
            let ui = app(SizedBox(width: 1400, height: 200, child: Ribbon(session: session, tab: tab, collapsed: false,
                                                                         onTab: { _ in }, onCollapse: {})))
            let all = KeyboardTraversal.shared.reachable().filter { $0.region == "ribbon" }
            let top = all.map { ($0.origin()!.dy / 10).rounded() }.min() ?? 0
            let bad = all.filter { ($0.origin()!.dy / 10).rounded() != top && $0.label() == nil }
            XCTAssertTrue(bad.isEmpty, "\(tab.title): \(bad.count) controls without a name")
            XCTAssertGreaterThan(all.count, 3, "\(tab.title): has controls")
            _ = ui
        }
    }

    func testSlideSorterTilesAreKeyboardStops() {
        let ui = app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
        ui.tap(text: "View"); ui.tap(text: "Slide Sorter")
        let tiles = KeyboardTraversal.shared.reachable().filter { ($0.label() ?? "").hasPrefix("Slide ") && $0.label() != "Slide Sorter" }
        XCTAssertFalse(tiles.isEmpty, "each sorter tile has a stop")
    }

    func testEveryRibbonControlHasAName() {
        var nameless: [String] = []
        var pages = 0
        func rowOf(_ s: KeyStop) -> Double { (s.origin()!.dy / 10).rounded() }
        func sweep(_ name: String, _ ui: WidgetTester) {
            // Every tab on the strip, whatever it is called: walk the strip's own stops.
            func strip() -> [KeyStop] {
                let all = KeyboardTraversal.shared.reachable().filter { $0.region == "ribbon" }
                let top = all.map { rowOf($0) }.min() ?? 0
                return all.filter { rowOf($0) == top }
            }
            for i in 0..<strip().count {
                let tabs = strip()
                guard i < tabs.count else { break }
                let title = tabs[i].label() ?? "tab \(i)"
                tabs[i].activate(); ui.pump()
                pages += 1
                let all = KeyboardTraversal.shared.reachable().filter { $0.region == "ribbon" }
                let top = all.map { rowOf($0) }.min() ?? 0
                for s in all where rowOf(s) != top && s.label() == nil {
                    nameless.append("\(name)/\(title) at \(Int(s.origin()!.dx)),\(Int(s.origin()!.dy))")
                }
            }
        }
        sweep("Writer", app(OfficeShell(initialPath: nil, startBlank: true)))
        sweep("Slides", app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in })))
        sweep("Sheets", app(SheetsShell(initialPath: nil, onSwitch: { _, _ in })))
        XCTAssertGreaterThan(pages, 20)
        XCTAssertEqual(nameless.count, 0, "nameless: \(nameless.prefix(60))")
    }

    func testEveryRibbonButtonOfEveryTabIsReachable() {
        let tabs = ["Home", "Insert", "Design", "Layout", "Transitions", "Review", "View", "Data", "Formulas",
                    "Page Layout", "Draw", "References", "Animations", "Slide Show"]
        var inspected = 0
        func sweep(_ name: String, _ ui: WidgetTester) {
            for tab in tabs where ui.has(text: tab) {
                ui.tap(text: tab)
                let want = buttonsOnScreen(ui)
                let got = KeyboardTraversal.shared.reachable().filter { $0.region != "page" && $0.region != "thumbnails" }.count
                inspected += want
                XCTAssertEqual(got, want, "\(name)/\(tab): \(want) buttons on screen, \(got) reachable by keyboard")
            }
        }
        sweep("Writer", app(OfficeShell(initialPath: nil, startBlank: true)))
        sweep("Slides", app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in })))
        sweep("Sheets", app(SheetsShell(initialPath: nil, onSwitch: { _, _ in })))
        XCTAssertGreaterThan(inspected, 150)
    }

    func testF6MovesBetweenRegions() {
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        XCTAssertGreaterThanOrEqual(KeyboardTraversal.shared.regions().count, 2)
        ui.press(.f6)
        let first = KeyboardTraversal.shared.focused?.region
        XCTAssertNotNil(first)
        ui.press(.f6)
        XCTAssertNotEqual(KeyboardTraversal.shared.focused?.region, first)
    }

    /// Every Writer dialog: Tab reaches each button, check box and text box, and wraps round; Esc closes it.
    func testEveryWriterDialogIsWalkableByTab() {
        let opens: [(String, (OfficeSession) -> Void)] = [
            ("Paragraph", { $0.onParagraphDialog?() }), ("Font", { $0.onFontDialog?() }),
            ("Page Setup", { $0.onPageSetupDialog?() }), ("Insert Table", { $0.onInsertTableDialog?() }),
            ("Borders", { $0.onBordersShadingDialog?() }), ("Numbering", { $0.onNumberingValueDialog?() }),
            ("List", { $0.onListFormatDialog?(true) }), ("Symbol", { $0.onSymbolDialog?() }),
        ]
        var opened = 0
        for (name, open) in opens {
            KeyboardTraversal.shared.reset()
            let ui = app(OfficeShell(initialPath: nil, startBlank: true))
            let session = ui.state(OfficeShellState.self)!.session
            let behind = buttonsOnScreen(ui)
            open(session); ui.pump()
            let reach = KeyboardTraversal.shared.reachable()
            guard !reach.isEmpty, reach.allSatisfy({ $0.modal }) else { continue }
            opened += 1
            XCTAssertEqual(reach.count, buttonsOnScreen(ui) - behind, "\(name): every control on screen has a keyboard stop")
            XCTAssertEqual(tabAround(ui), reach.count, "\(name): Tab must visit all \(reach.count) controls once")
            XCTAssertTrue(ui.press(.escape), name)
        }
        XCTAssertGreaterThanOrEqual(opened, 5, "the sweep must really open dialogs")
    }

    /// Every Sheets dialog: Tab reaches each control and Esc closes it.
    /// On an empty sheet the four data dialogs must say why they do not open, never do nothing; with data they open.
    /// An open drop-down menu is one modal keyboard region: Tab walks every item and activating one runs it.
    func testMenuItemsAreReachableByTabAndActivate() {
        KeyboardTraversal.shared.reset()
        var ran: [String] = []
        let menu = MenuFlyout(items: [
            MenuFlyoutItem(text: Text("One"), onPressed: { ran.append("One") }),
            MenuFlyoutItem(text: Text("Two"), onPressed: { ran.append("Two") }),
            MenuFlyoutItem(text: Text("Three"), onPressed: { ran.append("Three") }),
        ])
        let ui = app(Center(child: menu))
        ui.pump()
        let reach = KeyboardTraversal.shared.reachable()
        XCTAssertEqual(reach.count, 3, "each menu item has a keyboard stop")
        XCTAssertTrue(reach.allSatisfy { $0.modal })
        XCTAssertEqual(tabAround(ui), 3)
        KeyboardTraversal.shared.move(reverse: false)
        ui.press(.enter)
        XCTAssertEqual(ran.count, 1, "Enter runs the focused item")
        ui.dispose()
    }

    func testDataDialogsExplainThemselvesOnAnEmptySheetAndOpenWithData() {
        let cmds: [(String, SheetCommand, String)] = [
            ("Remove Duplicates", .removeDuplicates, DuplicatesProblem.nothingToCheck.message),
            ("Subtotal", .subtotal, SubtotalProblem.nothingToTotal.message),
            ("Sort", .sortDialog, SortProblem.nothingToSort.message),
            ("Text to Columns", .textToColumns, TextToColumnsProblem.oneColumn.message),
        ]
        for (name, cmd, message) in cmds {
            KeyboardTraversal.shared.reset()
            var ui = app(SheetsShell(initialPath: nil, onSwitch: { _, _ in }))
            var wb = ui.state(SheetsShellState.self)!.wb
            wb.onCommand?(cmd); ui.pump()
            XCTAssertTrue(ui.texts().contains(message), "\(name) on an empty sheet must say why: \(message)")
            XCTAssertTrue(KeyboardTraversal.shared.reachable().filter { $0.modal }.isEmpty, "\(name): no dialog on an empty sheet")
            KeyboardTraversal.shared.reset()
            ui = app(SheetsShell(initialPath: nil, onSwitch: { _, _ in }))
            wb = ui.state(SheetsShellState.self)!.wb
            wb.setInputs([(CellAddress(row: 0, col: 0), "Name"), (CellAddress(row: 0, col: 1), "Qty"),
                          (CellAddress(row: 1, col: 0), "a"), (CellAddress(row: 1, col: 1), "3"),
                          (CellAddress(row: 2, col: 0), "b"), (CellAddress(row: 2, col: 1), "5")])
            wb.onCommand?(cmd); ui.pump()
            if name == "Text to Columns" { continue }   // needs a one-column selection; covered by its own tests
            XCTAssertFalse(KeyboardTraversal.shared.reachable().filter { $0.modal }.isEmpty, "\(name) must open with data")
        }
    }

    func testEverySheetsDialogIsWalkableByTab() {
        let opens: [(String, SheetCommand)] = [
            ("Insert Cells", .cellsDialog(insert: true)), ("Delete Cells", .cellsDialog(insert: false)),
            ("Paste Special", .pasteSpecial), ("Conditional Format", .conditionalFormat),
            ("Data Validation", .dataValidation), ("Consolidate", .consolidate),
            ("Remove Duplicates", .removeDuplicates), ("Text to Columns", .textToColumns),
            ("Subtotal", .subtotal), ("Sort", .sortDialog), ("Table", .tableDialog),
            ("Name Manager", .nameManager), ("Protect Sheet", .protectSheetDialog),
            ("Protect Workbook", .protectWorkbookDialog), ("Page Setup", .pageSetup),
            ("Insert Function", .insertFunction),
        ]
        var opened = 0
        for (name, cmd) in opens {
            KeyboardTraversal.shared.reset()
            let ui = app(SheetsShell(initialPath: nil, onSwitch: { _, _ in }))
            let wb = ui.state(SheetsShellState.self)!.wb
            let behind = buttonsOnScreen(ui)
            wb.onCommand?(cmd); ui.pump()
            let reach = KeyboardTraversal.shared.reachable()
            guard !reach.isEmpty, reach.allSatisfy({ $0.modal }) else { print("KEYSWEEP not modal/none: \(name) stops=\(reach.count)"); continue }
            opened += 1
            let onScreen = buttonsOnScreen(ui) - behind
            print("KEYSWEEP \(name): stops=\(reach.count) controls=\(onScreen)")
            XCTAssertEqual(reach.count, onScreen, "\(name): every control on screen has a keyboard stop")
            XCTAssertEqual(tabAround(ui), reach.count, "\(name): Tab must visit all \(reach.count) controls once")
            XCTAssertTrue(ui.press(.escape), name)
        }
        XCTAssertGreaterThanOrEqual(opened, 8, "the sweep must really open dialogs")
    }

    /// Every Slides dialog: Tab reaches each control and Esc closes it.
    func testEverySlidesDialogIsWalkableByTab() {
        let opens: [(String, (OfficeSession) -> Void)] = [
            ("Find", { $0.onFind?(false) }), ("Replace", { $0.onFind?(true) }),
            ("Symbol", { $0.onSymbolDialog?() }), ("More Colors", { $0.onMoreColors?() }),
            ("Header and Footer", { $0.onHeaderFooter?() }), ("Alt Text", { $0.onAltText?() }),
            ("Text Options", { $0.onTextOptions?() }), ("Print", { $0.onPrint?() }),
            ("Shortcuts", { $0.onShortcuts?() }),
        ]
        var opened = 0
        for (name, open) in opens {
            KeyboardTraversal.shared.reset()
            let ui = app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
            let state = ui.state(SlidesShellState.self)!
            let deck = state.session.deck!
            deck.selectShapes([deck.currentSlide.shapes.first { $0.text != nil }!]); ui.pump()
            if name == "Alt Text" {
                let pic = deck.addPicture(ImageAttachment(data: Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!, width: 20, height: 20), naturalSize: Size(20, 20))
                deck.selectShapes([pic]); ui.pump()
            }
            if name == "Symbol" { ui.press(.enter); ui.pump() }     // typing in the shape, as the Symbol command needs
            let behind = buttonsOnScreen(ui)
            open(state.session); ui.pump()
            let reach = KeyboardTraversal.shared.reachable()
            XCTAssertFalse(reach.isEmpty, "\(name): the dialog must open")
            guard !reach.isEmpty else { continue }
            XCTAssertTrue(reach.allSatisfy { $0.modal }, "\(name): its controls must be one modal keyboard region")
            opened += 1
            let onScreen = buttonsOnScreen(ui) - behind
            XCTAssertEqual(reach.count, onScreen, "\(name): every control on screen has a keyboard stop")
            XCTAssertEqual(tabAround(ui), reach.count, "\(name): Tab must visit all \(reach.count) controls once")
            XCTAssertTrue(ui.press(.escape), name)
        }
        XCTAssertGreaterThanOrEqual(opened, 9, "the sweep must really open dialogs")
    }

    // MARK: Tab keeps its own meaning inside the editing surfaces

    func testTabInWriterTextInsertsATabAndDoesNotWalkTheRibbon() {
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        let session = ui.state(OfficeShellState.self)!.session
        ui.tap(at: Offset(640, 400))
        ui.type("a")
        ui.press(.tab); ui.type("b")
        XCTAssertNil(KeyboardTraversal.shared.focused)
        XCTAssertEqual(session.controller.document.paragraphs[0].text, "a\tb")
    }

    func testTabAtTheStartOfAWriterListItemIndentsIt() {
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        let c = ui.state(OfficeShellState.self)!.session.controller
        ui.tap(at: Offset(640, 400))
        c.toggleList(.bullet)
        XCTAssertEqual(c.currentParagraphStyle.listLevel, 0)
        ui.press(.tab)
        XCTAssertNil(KeyboardTraversal.shared.focused)
        XCTAssertEqual(c.currentParagraphStyle.listLevel, 1)
        XCTAssertFalse(c.document.paragraphs[0].text.contains("\t"))
    }

    func testTabInTheLastWriterTableCellAddsARow() {
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        let c = ui.state(OfficeShellState.self)!.session.controller
        ui.tap(at: Offset(640, 400))
        c.insertTable(rows: 2, columns: 2)
        func rows() -> Int { (c.document.paragraphs.compactMap { $0.cell?.row }.max() ?? -1) + 1 }
        XCTAssertEqual(rows(), 2)
        ui.press(.tab); ui.press(.tab); ui.press(.tab)      // cell 2, 3, 4
        XCTAssertEqual(rows(), 2)
        ui.press(.tab)                                      // past the last cell
        XCTAssertNil(KeyboardTraversal.shared.focused)
        XCTAssertEqual(rows(), 3)
    }

    func testTabWhileTypingInASlideShapeIndentsAndDoesNotWalkOrCycle() {
        let ui = app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
        let deck = ui.state(SlidesShellState.self)!.session.deck!
        let shape = deck.currentSlide.shapes.first { $0.text != nil }!
        deck.selectShapes([shape]); ui.pump()
        ui.press(.enter); ui.pump()                              // Enter edits the selected shape's text
        ui.type("x")
        XCTAssertEqual(shape.text!.document.paragraphs[0].text, "x", "the shape's editor must have the keyboard")
        ui.press(.tab)
        XCTAssertNil(KeyboardTraversal.shared.focused)
        XCTAssertTrue(deck.selection.first === shape, "Tab typed into the shape must not cycle the selection")
        let p = shape.text!.document.paragraphs[0]
        XCTAssertTrue(p.text.contains("\t") || p.style.listLevel > 0, "Tab indents or inserts a tab in the shape's text")
    }

    func testTabInSheetsMovesToTheNextCell() {
        let ui = app(SheetsShell(initialPath: nil, onSwitch: { _, _ in }))
        let wb = ui.state(SheetsShellState.self)!.wb
        ui.tap(at: Offset(300, 300))
        let before = wb.active
        ui.press(.tab)
        XCTAssertNil(KeyboardTraversal.shared.focused)
        XCTAssertEqual(wb.active.col, before.col + 1)
        XCTAssertEqual(wb.active.row, before.row)
    }

    func testTabInSlidesCyclesShapesAndF6LeavesAfterAClick() {
        let ui = app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
        let deck = ui.state(SlidesShellState.self)!.session.deck!
        let shapes = deck.currentSlide.shapes
        XCTAssertGreaterThanOrEqual(shapes.count, 2)
        deck.selectShapes([shapes[0]]); ui.pump()
        ui.press(.tab)
        XCTAssertNil(KeyboardTraversal.shared.focused)
        XCTAssertTrue(deck.selection.first === shapes[1])
        // F6 gets out to the ribbon; a click on the canvas gives Tab back to the slide.
        ui.press(.f6)
        XCTAssertNotNil(KeyboardTraversal.shared.focused)
        ui.tap(at: Offset(700, 400))
        XCTAssertNil(KeyboardTraversal.shared.focused)
    }

    /// Tab onto a control below the fold of a scrolling list, pane or gallery: it scrolls into view (both the plain
    /// scroll view and the lazy list), and the ring's corner is where the control is now drawn.
    func testTheRingScrollsIntoViewBelowTheFold() {
        let rows: () -> [Widget] = {
            (0..<30).map { i in KeyboardRow(label: "Item \(i)", activate: {}, child: SizedBox(height: 40, child: Text("Item \(i)"))) }
        }
        for kind in ["scroll view", "list"] {
            KeyboardTraversal.shared.reset()
            let c = ScrollController()
            let list: Widget = kind == "list" ? ListView(controller: c, children: rows())
                : SingleChildScrollView(controller: c, child: Column(children: rows()))
            let ui = app(Align(alignment: Alignment.topLeft, child: SizedBox(width: 300, height: 200, child: KeyboardRegion(name: "list", child: list))))
            ui.pump()
            ui.press(.f6)
            XCTAssertEqual(KeyboardTraversal.shared.focused?.label(), "Item 0", kind)
            for n in 1..<20 {
                ui.press(.tab); ui.pump()
                let f = KeyboardTraversal.shared.focused
                XCTAssertEqual(f?.label(), "Item \(n)", kind)
                guard let o = f?.origin() else { XCTFail("\(kind): Item \(n) has no place"); break }
                XCTAssertTrue(o.dy >= -0.01 && o.dy + 40 <= 200.01, "\(kind): Item \(n) drawn at \(o.dy), outside 0...200")
            }
            XCTAssertEqual(c.offset, 19 * 40 + 40 - 200, accuracy: 0.5, "\(kind): scrolled just enough")
            ui.press(.tab, shift: true); ui.pump()
            XCTAssertEqual(c.offset, 19 * 40 + 40 - 200, accuracy: 0.5, "\(kind): a row already in view does not scroll")
            ui.dispose()
        }
    }

    /// The Mac check of #3446: a menu a letter opens hangs under its button, its letters sit beside the items, File
    /// has F, and the ribbon's badges are one length per stage and never overlap.
    func testKeyTipBadgesAndMenusSitWhereWordPutsThem() {
        KeyboardTraversal.shared.reset()
        let ui = app(OfficeShell(initialPath: nil, startBlank: true))
        ui.pump()
        let kt = KeyboardTraversal.shared
        ui.press(.alt); ui.pump()
        let tabs = kt.tipCodes()
        XCTAssertEqual(tabs.first { $0.stop.label() == "File" }?.code, "F", "File has F, as in Word: \(tabs.map { "\($0.stop.label() ?? "")=\($0.code)" })")
        func badgesClear(_ codes: [(stop: KeyStop, code: String)], _ what: String) {
            XCTAssertEqual(Set(codes.map { $0.code.count }).count, 1, "\(what): every code has the same length")
            let placed = KeyTipLayer.place(codes.compactMap { t in t.stop.rect().map { (rect: $0, code: t.code) } }, inMenu: false)
            XCTAssertEqual(placed.count, codes.count)
            for (i, a) in placed.enumerated() {
                for b in placed[(i + 1)...] {
                    let ra = Rect.fromLTWH(a.at.dx, a.at.dy, a.size.width, a.size.height), rb = Rect.fromLTWH(b.at.dx, b.at.dy, b.size.width, b.size.height)
                    let across: Bool = ra.left < rb.right && rb.left < ra.right
                    let down: Bool = ra.top < rb.bottom && rb.top < ra.bottom
                    XCTAssertFalse(across && down, "\(what): \(a.code) overlaps \(b.code)")
                }
            }
        }
        badgesClear(tabs, "tabs")
        guard let home = tabs.first(where: { $0.stop.label() == "Home" }) else { return XCTFail("no Home") }
        ui.type(home.code); ui.pump()
        badgesClear(kt.tipCodes(), "Home")
        guard let b = kt.tipCodes().first(where: { $0.stop.label() == "Borders" }), let button = b.stop.rect() else { return XCTFail("no Borders") }
        ui.type(b.code); ui.pump(); ui.pump()
        guard let item = ui.elements().first(where: { ($0.widget as? Text)?.data == "Bottom Border" })?.findRenderObject() as? RenderBox else { return XCTFail("the Borders menu did not open") }
        let at = item.localToGlobal(Offset(0, 0))
        XCTAssertGreaterThanOrEqual(at.dy, button.bottom, "the menu opens below its button, not at the window's corner")
        XCTAssertLessThan(abs(at.dx - button.left), 200, "and beside it: button at \(button.left), menu text at \(at.dx)")
        let items = kt.tipCodes()
        guard let bottom = items.first(where: { $0.stop.label() == "Bottom Border" }), let row = bottom.stop.rect() else { return XCTFail("no letter for Bottom Border") }
        let badge = KeyTipLayer.place([(rect: row, code: bottom.code)], inMenu: true)[0]
        XCTAssertGreaterThanOrEqual(badge.at.dx, max(row.right, at.dx + item.size.width), "the letter sits beside the item, not on its text")
        let edge = KeyTipLayer.place([(rect: Rect.fromLTWH(1200, 100, 70, 24), code: "B")], inMenu: true, windowWidth: 1280)[0]
        XCTAssertLessThanOrEqual(edge.at.dx + edge.size.width, 1200, "at the window's right edge the letter goes on the item's left")
        ui.press(.escape); ui.press(.escape); ui.press(.escape)
        XCTAssertFalse(kt.tipsOn)
        ui.dispose()
    }

    /// The key-tip badges the layers actually drew, in global coordinates.
    private func drawnBadges(_ ui: WidgetTester) -> [(code: String, rect: Rect)] {
        var out: [(code: String, rect: Rect)] = []
        for e in ui.elements() {
            guard let d = e.widget as? DecoratedBox, (d.decoration as? BoxDecoration)?.color == Color(0xFF222222),
                  let b = e.findRenderObject() as? RenderBox, b.attached, b.hasSize else { continue }
            var code = ""
            func find(_ o: RenderObject) { if let p = o as? RenderParagraph { code = p.text.toPlainText() } else { o.visitChildren { find($0) } } }
            find(b)
            let at = b.localToGlobal(Offset(0, 0))
            out.append((code, Rect.fromLTWH(at.dx, at.dy, b.size.width, b.size.height)))
        }
        return out
    }

    /// No drawn badge covers another or a word on a control that has a tip.
    private func assertBadgesClearOfLabels(_ ui: WidgetTester, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        let badges = drawnBadges(ui)
        XCTAssertFalse(badges.isEmpty, "\(what): badges are drawn", file: file, line: line)
        guard let root = ui.elements().first?.findRenderObject() else { return XCTFail("no tree", file: file, line: line) }
        let stops = KeyboardTraversal.shared.tipCodes().compactMap { $0.stop.rect() }
        let labels = KeyTipLayer.labels(under: root, near: stops)
        XCTAssertFalse(labels.isEmpty, "\(what): the controls' words are found", file: file, line: line)
        for (i, a) in badges.enumerated() {
            for b in badges[(i + 1)...] where a.rect.overlaps(b.rect) {
                XCTFail("\(what): badge \(a.code) \(a.rect) overlaps badge \(b.code) \(b.rect)", file: file, line: line)
            }
            for l in labels where a.rect.overlaps(l) {
                XCTFail("\(what): badge \(a.code) \(a.rect) covers a label at \(l)", file: file, line: line)
            }
        }
    }

    /// U-KEY-3 (Mac job 122): every tab's letter shows its own commands' badges (only Home did: the badges were
    /// worked out before the new page was laid out), and no badge covers a button's words or another badge.
    func testEveryTabsKeyTipsAreDrawnClearOfTheButtonsWords() {
        for (name, shell) in [("Writer", OfficeShell(initialPath: nil, startBlank: true) as Widget),
                              ("Slides", SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))] {
            KeyboardTraversal.shared.reset()
            let ui = app(shell)
            ui.pump()
            let kt = KeyboardTraversal.shared
            ui.press(.alt); ui.pump()
            let tabs = kt.tipCodes().filter { $0.stop.label() != "File" }.map { (label: $0.stop.label() ?? "", code: $0.code) }
            XCTAssertGreaterThanOrEqual(tabs.count, 4, name)
            for tab in tabs {
                ui.type(tab.code); ui.pump(); ui.pump()
                XCTAssertTrue(kt.tipsOn, "\(name) \(tab.label)")
                XCTAssertFalse(kt.tipCodes().isEmpty, "\(name) \(tab.label): its commands have letters")
                assertBadgesClearOfLabels(ui, "\(name) \(tab.label)")
                ui.press(.escape); ui.pump()
            }
            ui.press(.escape)
            XCTAssertFalse(kt.tipsOn)
            ui.dispose()
        }
        // Two buttons side by side, each with a word along its bottom: the badges go elsewhere, apart.
        let placed = KeyTipLayer.place([(rect: Rect.fromLTWH(0, 0, 40, 60), code: "FI"), (rect: Rect.fromLTWH(42, 0, 40, 60), code: "RE")],
                                       inMenu: false, labels: [Rect.fromLTWH(2, 44, 36, 14), Rect.fromLTWH(44, 44, 36, 14)])
        let r = placed.map { Rect.fromLTWH($0.at.dx, $0.at.dy, $0.size.width, $0.size.height) }
        XCTAssertFalse(r[0].overlaps(r[1]))
        XCTAssertFalse(r[0].overlaps(Rect.fromLTWH(2, 44, 36, 14)) || r[1].overlaps(Rect.fromLTWH(44, 44, 36, 14)))
    }

    /// Mac job 122: tiles scrolled out of the Shapes gallery have no letter; only those it shows do, inside it.
    func testShapesGalleryLettersOnlyOnTheTilesItShows() throws {
        KeyboardTraversal.shared.reset()
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }), title: "Test"),
                              size: Size(1000, 700))
        let kt = KeyboardTraversal.shared
        // Alt, Home, then Shapes (through the Drawing group's button when the ribbon folded it), as a user would.
        ui.press(.alt); ui.pump()
        guard let home = kt.tipCodes().first(where: { $0.stop.label() == "Home" }) else { return XCTFail("no Home") }
        ui.type(home.code); ui.pump(); ui.pump()
        func open(_ label: String) -> Bool {
            guard let t = kt.tipCodes().first(where: { $0.stop.label() == label }) else { return false }
            ui.type(t.code); ui.pump(); ui.pump(); return true
        }
        // The button is "Insert a shape" where the Drawing group is open; where the Mac's wider words fold it, the group's own
        // "Shapes" button (the same gallery) or the group's folded button, then "Insert a shape".
        if !open("Insert a shape") && !open("Shapes") { XCTAssertTrue(open("Drawing group")); XCTAssertTrue(open("Insert a shape")) }
        let grid = try XCTUnwrap(ui.elements().first { ($0.widget.key as? ValueKey<String>)?.value == "shape-grid-panel" }?
            .findRenderObject() as? RenderBox)
        let g = grid.localToGlobal(Offset(0, 0))
        let panel = Rect.fromLTWH(g.dx, g.dy, grid.size.width, grid.size.height)
        // The gallery's tiles: its stops that lie in the panel's columns, at or below its top.
        let tiles = kt.reachable().filter { $0.modal }.compactMap { s in s.rect().map { (stop: s, rect: $0) } }
            .filter { $0.rect.left >= panel.left - 1 && $0.rect.right <= panel.right + 1 && $0.rect.top >= panel.top - 1 }
        XCTAssertTrue(tiles.contains { !panel.contains($0.rect.center) }, "the gallery is taller than its panel (else this proves nothing)")
        for t in tiles { XCTAssertEqual(t.stop.shows(), panel.contains(t.rect.center), "\(t.stop.label() ?? "") at \(t.rect)") }
        let lettered = kt.tipCodes().filter { $0.stop.modal }
        // OPEN: no gallery tile gets a letter here yet (Mac job 122 saw some); when they do, only shown ones may.
        for t in lettered { XCTAssertTrue(t.stop.shows(), "\(t.stop.label() ?? "") is out of sight but has \(t.code)") }
        for b in drawnBadges(ui) where b.rect.top >= panel.top {
            XCTAssertTrue(panel.contains(b.rect.center), "badge \(b.code) at \(b.rect) is drawn outside the gallery \(panel)")
        }
        ui.dispose()
    }

    /// A gallery's tiles sit side by side: a badge past a tile's right end would cover the next tile's face, so it sits on its own tile.
    func testAGalleryTilesBadgeSitsOnTheTileNotOnItsNeighbour() {
        let tiles = (0 ..< 4).map { Rect.fromLTWH(Double($0) * 24, 0, 24, 24) }
        let placed = KeyTipLayer.place(tiles.enumerated().map { (rect: $0.element, code: "T\($0.offset)") }, inMenu: true, windowWidth: 400)
        for (tile, p) in zip(tiles, placed) {
            let b = Rect.fromLTWH(p.at.dx, p.at.dy, p.size.width, p.size.height)
            XCTAssertTrue(tile.contains(b.center), "badge \(p.code) at \(b) is on its tile \(tile)")
        }
        // A wide item (a menu row) keeps the badge just past its end.
        let row = KeyTipLayer.place([(rect: Rect.fromLTWH(0, 0, 200, 24), code: "ZZ")], inMenu: true, windowWidth: 400)
        XCTAssertEqual(row[0].at.dx, 204, accuracy: 0.1)
    }

    /// Mac job 121: Alt held through a pointer drag (drawing a shape with Alt to skip the grid) is not a tap: releasing
    /// it shows no key tips. A clean Alt press and release still does.
    func testAltHeldThroughADragShowsNoKeyTips() {
        KeyboardTraversal.shared.reset()
        let ui = app(SlidesShell(initialPath: nil, startBlank: true, onSwitch: { _, _ in }))
        ui.pump()
        ui.drag(from: Offset(500, 400), to: Offset(600, 450), modifiers: [.alt], kind: .mouse)
        ui.pump()
        XCTAssertFalse(KeyboardTraversal.shared.tipsOn, "Alt released after an Alt+drag")
        ui.press(.alt)
        XCTAssertTrue(KeyboardTraversal.shared.tipsOn, "a clean Alt tap")
        ui.press(.alt)
        ui.dispose()
    }
}
