// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import FlutterSwiftBridge
@testable import OfficeText
@testable import OfficeApp

/// Word on iPad (mac-ipad job 135): a finger draws Insert > Shapes; the keyboard's typing fills a protected form's
/// blank text field; a tap opens a legacy drop-down's list; the edit menu offers only what a protected form allows.
final class WordTouchFormsTests: XCTestCase {
    private func settle(_ ui: WidgetTester) { for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }

    /// A protected form: "Name: " and a legacy text field showing its five-en-space blank, then a legacy drop-down.
    private func form() throws -> RichDocument {
        var doc = try DocxFormat.read(try DocxTests._protectedFormDocx()).document
        XCTAssertTrue(doc.formsProtected)
        doc.paragraphs = Array(doc.paragraphs.prefix(2))
        return doc
    }

    func testAFingerDrawsAShape() throws {
        let c = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "one")]))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true, pageSetup: .letter)),
                                        title: "T"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        c.pendingShape = { x, y, w, h in TextBoxInsert.makeShape(preset: "rect", width: w, height: h, number: 1, page: (x, y)) }
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        ui.drag(from: box.localToGlobal(Offset(200, 200)), to: box.localToGlobal(Offset(320, 280)), steps: 6, kind: .touch)
        settle(ui)
        let shape = try XCTUnwrap(c.document.paragraphs.first { $0.image?.float != nil }?.image, "the finger's drag drew the shape")
        XCTAssertGreaterThan(shape.width, 40); XCTAssertGreaterThan(shape.height, 30)
        XCTAssertNil(c.pendingShape, "one shape per pick, as with a mouse")
    }

    func testTheKeyboardFillsABlankTextField() throws {
        let wasEnabled = TextInputChannel.enabled, wasSender = PlatformDispatcher.instance.platformMessageSender
        TextInputChannel.enabled = true
        PlatformDispatcher.instance.platformMessageSender = { _, _, reply in reply?(nil) }
        defer { TextInputChannel.enabled = wasEnabled; PlatformDispatcher.instance.platformMessageSender = wasSender }
        let c = RichDocumentController(document: try form())
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true)),
                                        title: "T"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        // A tap at the blank's end leaves the caret there (no Tab selected the field).
        c.moveTo(RichPosition(paragraph: 1, offset: 11), extend: false)
        ui.pump()
        for ch in "Ada" {
            XCTAssertTrue(TextInputChannel.playTyping(String(ch)))
            ui.pump()
        }
        XCTAssertEqual(c.document.paragraphs[1].text, "Name: Ada", "the letters replace the blank, in order")
        XCTAssertEqual(c.selection.focus, RichPosition(paragraph: 1, offset: 9))
    }

    /// A protected form holding a legacy drop-down: "Fruit: Mango & lime today", the field over 7..<19.
    private func dropDownForm() throws -> RichDocument {
        let doc = try DocxFormat.read(try dropDownFormData()).document
        XCTAssertTrue(doc.formsProtected)
        return doc
    }

    private func dropDownFormData() throws -> Data {
        var entries = try Zip.read(try DocxFormat.write(RichDocument(paragraphs: [RichParagraph(text: "a")]), pageSetup: .letter))
        let di = try XCTUnwrap(entries.firstIndex { $0.name == "word/document.xml" })
        var xml = String(decoding: entries[di].data, as: UTF8.self)
        let body = try XCTUnwrap(xml.rangeOfSubstring("<w:body>")).upperBound ..< (try XCTUnwrap(xml.rangeOfSubstring("<w:sectPr"))).lowerBound
        xml.replaceSubrange(body, with: "<w:p><w:r><w:t xml:space=\"preserve\">Fruit: </w:t></w:r>"
            + "<w:r><w:fldChar w:fldCharType=\"begin\"><w:ffData><w:name w:val=\"Fruit\"/><w:enabled/><w:calcOnExit w:val=\"0\"/>"
            + "<w:ddList><w:result w:val=\"1\"/><w:listEntry w:val=\"Kiwi\"/>"
            + "<w:listEntry w:val=\"Mango &amp; lime\"/><w:listEntry w:val=\"Papaya\"/></w:ddList></w:ffData></w:fldChar></w:r>"
            + "<w:r><w:instrText xml:space=\"preserve\"> FORMDROPDOWN </w:instrText></w:r><w:r><w:fldChar w:fldCharType=\"end\"/></w:r>"
            + "<w:r><w:t xml:space=\"preserve\"> today</w:t></w:r></w:p>")
        entries[di] = ZipEntry(name: "word/document.xml", data: Data(xml.utf8))
        if let si = entries.firstIndex(where: { $0.name == "word/settings.xml" }) {
            var st = String(decoding: entries[si].data, as: UTF8.self)
            let end = try XCTUnwrap(st.rangeOfSubstring("</w:settings>"))
            st.replaceSubrange(end, with: "<w:documentProtection w:edit=\"forms\" w:enforcement=\"1\"/></w:settings>")
            entries[si] = ZipEntry(name: "word/settings.xml", data: Data(st.utf8))
        }
        return try Zip.write(entries)
    }

    func testATapOpensALegacyDropDown() throws {
        let c = RichDocumentController(document: try dropDownForm())
        var opened: [String] = []
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light),
                                        home: SizedBox(width: 800, height: 600, child: RichEditable(controller: c, autofocus: true,
                                            onDropDown: { _, d, _ in opened.append(d.entries.map(\.text).joined(separator: ",")) })),
                                        title: "T"), size: Size(1280, 800))
        defer { ui.dispose() }
        settle(ui)
        let st = try XCTUnwrap(ui.state(RichEditableState.self))
        let r = try XCTUnwrap(st.caretRectOnScreen(RichPosition(paragraph: 0, offset: 10)))
        ui.tap(at: Offset(r.left, r.top + r.height / 2), kind: .touch)
        settle(ui)
        XCTAssertEqual(opened, ["Kiwi,Mango & lime,Papaya"], "a finger's tap on the field opens its list")
    }

    /// The same in the app: the list shows.
    func testATapOpensALegacyDropDownInTheApp() throws {
        let wasEnabled = TextInputChannel.enabled, wasSender = PlatformDispatcher.instance.platformMessageSender
        TextInputChannel.enabled = true   // iPad: the editor talks to the on-screen keyboard
        var sent: [String] = []
        PlatformDispatcher.instance.platformMessageSender = { ch, _, reply in sent.append(ch); reply?(nil) }
        defer { TextInputChannel.enabled = wasEnabled; PlatformDispatcher.instance.platformMessageSender = wasSender }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("touch-dd-\(getpid())").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/form.docx"
        try dropDownFormData().write(to: URL(fileURLWithPath: path))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: path),
                                        title: "T"), size: Size(1180, 820))
        defer { ui.dispose() }
        settle(ui)
        XCTAssertFalse(ui.texts().contains("Papaya"))
        let st = try XCTUnwrap(ui.state(RichEditableState.self))
        let r = try XCTUnwrap(st.caretRectOnScreen(RichPosition(paragraph: 0, offset: 10)))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        ui.tap(at: box.localToGlobal(Offset(r.left, r.top + r.height / 2)), kind: .touch)
        settle(ui)
        XCTAssertTrue(ui.texts().contains("Papaya"), "the list is open \(sent)")
    }

    /// The long-press (and right-click) menu under forms protection: in a field, Cut, Copy and Paste, no formatting;
    /// outside one, Copy only.
    func testLongPressMenuUnderFormsProtection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("touch-cm-\(getpid())").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let path = dir + "/form.docx"
        try DocxTests._protectedFormDocx().write(to: URL(fileURLWithPath: path))
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: path),
                                        title: "T"), size: Size(1180, 820))
        defer { ui.dispose() }
        settle(ui)
        let st = try XCTUnwrap(ui.state(RichEditableState.self))
        let box = try XCTUnwrap(ui.elements().first { $0.widget is RichEditable }?.findRenderObject() as? RenderBox)
        func menu(at pos: RichPosition) throws -> Set<String> {
            let r = try XCTUnwrap(st.caretRectOnScreen(pos))
            // The ribbon has its own Cut, Paste and Copy: the menu's labels are those that show up more often
            // once it is open.
            func counts() -> [String: Int] { (ui.texts() + ui.tips()).reduce(into: [:]) { $0[$1, default: 0] += 1 } }
            let before = counts()
            ui.click(at: box.localToGlobal(Offset(r.left, r.top + r.height / 2)), buttons: kSecondaryButton, kind: .mouse)
            settle(ui)
            let shown = Set(counts().filter { $0.value > before[$0.key, default: 0] }.keys)
            XCTAssertTrue(shown.contains("Select All"), "the menu is open: \(shown)")
            ui.press(.escape); settle(ui)
            return shown
        }
        let field = try menu(at: RichPosition(paragraph: 1, offset: 8))
        XCTAssertTrue(field.isSuperset(of: ["Cut", "Copy", "Paste"]), "\(field)")
        XCTAssertTrue(field.isDisjoint(with: ["Bold", "Italic", "Underline", "Link…", "Paste: Keep Text Only"]), "\(field)")
        let body = try menu(at: RichPosition(paragraph: 0, offset: 3))
        XCTAssertTrue(body.contains("Copy"), "\(body)")
        XCTAssertTrue(body.isDisjoint(with: ["Cut", "Paste", "Bold", "Link…", "Paste: Keep Text Only"]), "\(body)")
    }

    func testEditMenuUnderFormsProtection() throws {
        let c = RichDocumentController(document: try form())
        let scene = OfficeScene()
        var titles: [String] = []
        scene.editMenuRequested = { _, _, _, _, items, _ in titles = items.map(\.title) }
        // In the field: what it takes is text, so Cut, Copy and Paste; no formatting.
        c.selection = RichSelection(anchor: RichPosition(paragraph: 1, offset: 6), focus: RichPosition(paragraph: 1, offset: 11))
        scene.showTouchMenu(Rect.fromLTWH(0, 0, 10, 10), controller: c)
        XCTAssertTrue(titles.contains("Cut") && titles.contains("Paste") && titles.contains("Copy"), "\(titles)")
        XCTAssertFalse(titles.contains("Bold") || titles.contains("Italic") || titles.contains("Underline"), "\(titles)")
        // In the body text: Copy only.
        c.selection = RichSelection(anchor: RichPosition(paragraph: 0, offset: 0), focus: RichPosition(paragraph: 0, offset: 6))
        scene.showTouchMenu(Rect.fromLTWH(0, 0, 10, 10), controller: c)
        XCTAssertTrue(titles.contains("Copy"))
        XCTAssertFalse(titles.contains("Cut") || titles.contains("Paste") || titles.contains("Bold"), "\(titles)")
        // Unprotected, all of it.
        let open = RichDocumentController(document: RichDocument(paragraphs: [RichParagraph(text: "hello")]))
        open.selectAll()
        scene.showTouchMenu(Rect.fromLTWH(0, 0, 10, 10), controller: open)
        XCTAssertTrue(titles.contains("Cut") && titles.contains("Bold"), "\(titles)")
    }
}
