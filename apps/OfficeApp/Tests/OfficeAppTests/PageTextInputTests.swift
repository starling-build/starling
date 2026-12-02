import XCTest
import Flutter
import FlutterSwiftBridge
import OfficeText
@testable import OfficeApp

/// The web page's text-input plugin (PageTextInputPlugin): an input method's
/// marked text shows in the editor as it composes ("n", "ni", "你"), committed
/// text replaces it, a cancelled composition takes it away, and the caret's
/// place goes back to the page for the candidate window. Before it, the web
/// build had no plugin: nothing showed until the commit, and the page's
/// hidden field sat at the window's corner.
final class PageTextInputTests: XCTestCase {
    private var _wasEnabled = false
    private var _caret: (Double, Double, Double, Double)? = nil

    override func setUp() {
        _wasEnabled = TextInputChannel.enabled
        TextInputChannel.enabled = true
        TextInputChannel.plugin = PageTextInputPlugin(caret: { [unowned self] x, y, w, h in self._caret = (x, y, w, h) })
    }

    override func tearDown() {
        TextInputChannel.plugin = nil
        TextInputChannel.enabled = _wasEnabled
    }

    private func settle(_ ui: WidgetTester) {
        for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    func testMarkedTextShowsInTheDocumentAndTheCommitReplacesIt() throws {
        let plugin = try XCTUnwrap(TextInputChannel.plugin)
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "Start ")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true)),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        c.moveTo(RichPosition(paragraph: 0, offset: 6), extend: false)
        ui.pump()
        XCTAssertTrue(plugin.isAttached, "the editor is the plugin's client")

        XCTAssertTrue(plugin.compose("n", cursor: 1)); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].text, "Start n", "the first key of the composition shows at once")
        XCTAssertEqual(c.composingRange?.range, 6 ..< 7, "and is marked (drawn underlined)")
        plugin.compose("ni", cursor: 2); ui.pump()
        plugin.compose("ni hao", cursor: 6); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].text, "Start ni hao")
        XCTAssertEqual(c.composingRange?.range, 6 ..< 12)
        XCTAssertEqual(c.selection.focus.offset, 12)

        XCTAssertTrue(plugin.commit("你好")); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].text, "Start 你好", "the commit replaces the marked text")
        XCTAssertNil(c.composingRange)
        XCTAssertEqual(c.selection.focus.offset, 8)

        plugin.compose("ka", cursor: 2); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].text, "Start 你好ka")
        plugin.compose("", cursor: 0); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].text, "Start 你好", "a cancelled composition takes its text away")
        XCTAssertNil(c.composingRange)

        // A plain key the editor declined, typed through the plugin.
        plugin.commit("!"); ui.pump()
        XCTAssertEqual(c.document.paragraphs[0].text, "Start 你好!")
    }

    /// A read-only post is read, not typed in: the editor that holds it must not become the plugin's client, because
    /// attaching asks the page for its keyboard, and a phone then raised the keyboard on every tap in a post (the
    /// viewport flipped between full and half height nine times in ten seconds).
    func testAReadOnlyDocumentNeverAsksThePageForItsKeyboard() throws {
        var shows = 0
        TextInputChannel.plugin = PageTextInputPlugin(keyboard: { show in if show { shows += 1 } }, caret: { _, _, _, _ in })
        let plugin = try XCTUnwrap(TextInputChannel.plugin)
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "A post you read")]))
        c.readOnly = true
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true)),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        XCTAssertFalse(plugin.isAttached, "a read-only editor is not the plugin's client")
        XCTAssertEqual(shows, 0, "and the page's keyboard is never asked for")
    }

    func testAnEditableDocumentStillAsksThePageForItsKeyboard() throws {
        var shows = 0
        TextInputChannel.plugin = PageTextInputPlugin(keyboard: { show in if show { shows += 1 } }, caret: { _, _, _, _ in })
        let plugin = try XCTUnwrap(TextInputChannel.plugin)
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "A page you type in")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true)),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        XCTAssertTrue(plugin.isAttached)
        XCTAssertGreaterThan(shows, 0, "typing in a page raises the keyboard, as before")
    }

    func testTheCaretGoesToThePageForTheCandidateWindow() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "One"), RichParagraph(text: "Two")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true)),
                                        title: "Test"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        c.moveTo(RichPosition(paragraph: 0, offset: 3), extend: false)
        settle(ui)
        let first = try XCTUnwrap(_caret, "the page heard where the caret is")
        XCTAssertGreaterThan(first.3, 4, "with the line's height")
        c.moveTo(RichPosition(paragraph: 1, offset: 0), extend: false)
        settle(ui)
        let second = try XCTUnwrap(_caret)
        XCTAssertGreaterThan(second.1, first.1, "and follows it to the next line")
        XCTAssertLessThan(second.0, first.0, "and to its start")
    }

    func testAFieldShowsItsMarkedTextToo() throws {
        let plugin = try XCTUnwrap(TextInputChannel.plugin)
        let text = TextEditingController(text: "")
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 300, height: 40, child: FluentTextBox(controller: text, autofocus: true)),
                                        title: "Test"), size: Size(800, 600))
        defer { ui.dispose() }
        settle(ui)
        XCTAssertTrue(plugin.isAttached, "the field is the plugin's client")
        plugin.compose("か", cursor: 1); ui.pump()
        XCTAssertEqual(text.text, "か")
        plugin.commit("漢字"); ui.pump()
        XCTAssertEqual(text.text, "漢字")
        plugin.compose("한", cursor: 1); ui.pump()
        plugin.commit("한국"); ui.pump()
        XCTAssertEqual(text.text, "漢字한국")
    }
}
