// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import Flutter
import OfficeText
import FlutterSwiftBridge
@testable import OfficeApp

final class SlideMasterViewTests: XCTestCase {
    private func _deck() throws -> DeckController {
        let d = SlidesSample.make()
        // Through a file, so the deck has a real package with masters and layouts.
        let data = try Pptx.write(d)
        let (state, theme, pkg) = try Pptx.read(data)
        let deck = DeckController()
        deck.load(state, theme: theme, package: pkg)
        return deck
    }

    private func _layoutNames(_ d: DeckController) -> [String] {
        d.slides.compactMap { $0.masterRole }.filter { $0.kind == .layout }.map(\.name)
    }

    private func _reopen(_ d: DeckController) throws -> (DeckState, PptxPackage) {
        let (s, _, p) = try Pptx.read(try Pptx.write(d))
        return (s, p)
    }

    private func _checkXML(_ p: PptxPackage) {
        for (name, data) in p.parts where name.hasSuffix(".xml") || name.hasSuffix(".rels") {
            XCTAssertNotNil(XNode.parse(data), "\(name) does not parse")
        }
    }

    func testEnterListsMasterAndLayouts() throws {
        let d = try _deck()
        let before = d.slides.count
        try d.enterMasterView()
        XCTAssertTrue(d.inMasterView)
        XCTAssertEqual(d.slides.first?.masterRole?.kind, .master)
        XCTAssertGreaterThan(_layoutNames(d).count, 0)
        try d.closeMasterView()
        XCTAssertFalse(d.inMasterView)
        XCTAssertEqual(d.slides.count, before)
    }

    func testNoEditKeepsLayouts() throws {
        let d = try _deck()
        let (_, p0) = try _reopen(d)
        try d.enterMasterView()
        try d.closeMasterView()
        let (_, p1) = try _reopen(d)
        func layouts(_ p: PptxPackage) -> [String] { p.parts.keys.filter { $0.hasPrefix("ppt/slideLayouts/slideLayout") && $0.hasSuffix(".xml") }.sorted() }
        XCTAssertEqual(layouts(p0), layouts(p1))
        _checkXML(p1)
    }

    func testRenameDuplicateInsertDelete() throws {
        let d = try _deck()
        try d.enterMasterView()
        let n0 = _layoutNames(d).count
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .layout }!)
        d.renameMasterPage("My Layout")
        d.duplicateLayout()
        d.insertLayout()
        XCTAssertEqual(_layoutNames(d).count, n0 + 2)
        d.insertMasterPlaceholder("body")
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        if let t = d.currentSlide.shapes.first(where: { $0.phType == "title" }) { t.text?.setFontSize(40); t.text?.toggleItalic() }
        try d.closeMasterView()
        let (_, p) = try _reopen(d)
        _checkXML(p)
        let parts = p.parts.keys.filter { $0.hasPrefix("ppt/slideLayouts/slideLayout") && $0.hasSuffix(".xml") }
        XCTAssertEqual(parts.count, n0 + 2)
        let names = parts.compactMap { p.xml($0)?.descendant("p:cSld")?["name"] }
        XCTAssertTrue(names.contains("My Layout"))
        XCTAssertTrue(names.contains("1_My Layout"))
        XCTAssertTrue(names.contains("Custom Layout"))
        let master = p.xml("ppt/slideMasters/slideMaster1.xml")
        XCTAssertEqual(master?.descendant("p:sldLayoutIdLst")?.all("p:sldLayoutId").count, n0 + 2)
        // Every layout is in the master's rels and the content types.
        for part in parts { XCTAssertNotNil(p.overrides[part], part) }
    }

    func testDeleteLayoutRepointsSlides() throws {
        let d = try _deck()
        try d.enterMasterView()
        let n0 = _layoutNames(d).count
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .layout }!)
        XCTAssertTrue(d.canDeleteLayout)
        d.deleteLayout()
        XCTAssertEqual(_layoutNames(d).count, n0 - 1)
        try d.closeMasterView()
        let (s, p) = try _reopen(d)
        _checkXML(p)
        XCTAssertEqual(s.slides.count, d.slides.count)
        let parts = p.parts.keys.filter { $0.hasPrefix("ppt/slideLayouts/slideLayout") && $0.hasSuffix(".xml") }
        XCTAssertEqual(parts.count, n0 - 1)
        for k in p.parts.keys where k.hasPrefix("ppt/slides/slide") && k.hasSuffix(".xml") {
            let rels = p.rels(k)
            let target = rels.first { $0.type.hasSuffix("/slideLayout") }?.target
            XCTAssertNotNil(target, k)
        }
    }

    func testSaveWhileOpen() throws {
        let d = try _deck()
        try d.enterMasterView()
        d.select(1)
        d.renameMasterPage("Saved Open")
        let data = try Pptx.write(d)
        let (_, _, p) = try Pptx.read(data)
        let names = p.parts.keys.filter { $0.hasPrefix("ppt/slideLayouts/slideLayout") && $0.hasSuffix(".xml") }.compactMap { p.xml($0)?.descendant("p:cSld")?["name"] }
        XCTAssertTrue(names.contains("Saved Open"))
    }


    private func _deckWithListStyle() throws -> DeckController { try _deck() }

    private func _layout1(_ d: DeckController) throws -> String {
        let (_, p) = try _reopen(d)
        return String(decoding: p.parts["ppt/slideLayouts/slideLayout1.xml"] ?? Data(), as: UTF8.self)
    }

    func testEditedPlaceholderKeepsListStyle() throws {
        for edit in 0 ..< 5 {
            let d = try _deckWithListStyle()
            try d.enterMasterView()
            let page = d.slides.firstIndex { $0.masterRole?.part == "ppt/slideLayouts/slideLayout1.xml" }!
            d.select(page)
            let title = d.currentSlide.shapes.first { $0.phType == "ctrTitle" || $0.phType == "title" }!
            d.selectShapes([title])
            switch edit {
            case 0: d.setFill(Color(0xFF3366CC))
            case 1: d.setSize(width: title.frame.width - 10)
            case 2: title.text?.replaceText(in: 0, 0 ..< (title.text?.document.paragraphs[0].text.count ?? 0), with: "A new title")
            case 3: d.renameMasterPage("Named")
            default: break
            }
            try d.closeMasterView()
            let x = try _layout1(d)
            XCTAssertTrue(x.containsSubstring("<a:lstStyle><a:lvl1pPr algn=\"ctr\" indent=\"0\" marL=\"0\"><a:buNone/><a:defRPr sz=\"6000\"/>"), "edit \(edit): \(x.rangeOfSubstring("<a:lstStyle").map { String(x[$0.lowerBound...].prefix(260)) } ?? "none")")
        }
    }

    private func _selectFirstParagraph(_ s: SlideShape) {
        guard let c = s.text else { return }
        let n = c.document.paragraphs[0].text.count
        c.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        c.moveTo(RichPosition(paragraph: 0, offset: n), extend: true)
    }

    func testMasterFontControlsChangeTextStyles() throws {
        let d = try _deck()
        let (_, before) = try _reopen(d)
        let old = String(decoding: before.parts["ppt/slideMasters/slideMaster1.xml"] ?? Data(), as: UTF8.self)
        try d.enterMasterView()
        let page = d.slides.firstIndex { $0.masterRole?.kind == .master }!
        d.select(page)
        let title = d.currentSlide.shapes.first { $0.phType == "title" }!
        _selectFirstParagraph(title)
        title.text?.setFontSize(33)
        title.text?.toggleItalic()
        title.text?.setFontFamily("Georgia")
        let body = d.currentSlide.shapes.first { $0.phType == "body" }!
        _selectFirstParagraph(body)
        body.text?.setFontSize(21)
        try d.closeMasterView()
        let (_, p) = try _reopen(d)
        _checkXML(p)
        let x = String(decoding: p.parts["ppt/slideMasters/slideMaster1.xml"] ?? Data(), as: UTF8.self)
        let root = XNode.parse(Data(x.utf8))!
        let tx = root.first("p:txStyles")!
        let tl = tx.first("p:titleStyle")!.first("a:lvl1pPr")!.first("a:defRPr")!
        XCTAssertEqual(tl["sz"], "3300")
        XCTAssertEqual(tl["i"], "1")
        XCTAssertEqual(tl.first("a:latin")?["typeface"], "Georgia")
        let bl = tx.first("p:bodyStyle")!.first("a:lvl1pPr")!.first("a:defRPr")!
        XCTAssertEqual(bl["sz"], "2100")
        // A level the view did not touch keeps its text style, and a title edit leaves the body style alone.
        let oldRoot = XNode.parse(Data(old.utf8))!
        let b3 = { (r: XNode) in r.first("p:txStyles")!.first("p:bodyStyle")!.first("a:lvl9pPr").map { PptxXML.serialize($0) } }
        XCTAssertEqual(b3(root), b3(oldRoot))
        XCTAssertNil(bl["i"])
    }

    func testWriteCheckDeck() throws {
        guard let out = ProcessInfo.processInfo.environment["STARLING_MASTER_OUT"] else { return }
        let d = try _deck()
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .layout }!)
        d.renameMasterPage("Renamed Layout")
        d.duplicateLayout()
        d.insertLayout()
        d.insertMasterPlaceholder("body")
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        if let t = d.currentSlide.shapes.first(where: { $0.phType == "title" }) { t.text?.setFontSize(40); t.text?.toggleItalic() }
        try d.closeMasterView()
        try Pptx.write(d).write(to: URL(fileURLWithPath: out))
    }

    // A deck whose slide titles and layouts 2-7 say nothing about the title's size or italic
    // (layout 1, Title Slide, keeps its 60 pt, as PowerPoint's own default template does).
    private func _cleanTitleDeck() throws -> Data {
        var pkg = PptxPackage(try Zip.read(try Pptx.write(SlidesSample.make())))
        func titles(_ x: String, _ f: (String) -> String) -> String {
            let re = try! NSRegularExpression(pattern: "<p:sp>.*?</p:sp>", options: [.dotMatchesLineSeparators])
            var out = x
            for m in re.matches(in: x, range: NSRange(x.startIndex..., in: x)).reversed() {
                let r = Range(m.range, in: x)!
                let sp = String(x[r])
                guard sp.range(of: "type=\"title\"") != nil || sp.range(of: "type=\"ctrTitle\"") != nil else { continue }
                out.replaceSubrange(Range(m.range, in: out)!, with: f(sp))
            }
            return out
        }
        func strip(_ sp: String, tags: String, attrs: String) -> String {
            let tag = try! NSRegularExpression(pattern: "<a:(\(tags))\\b[^>]*>")
            let attr = try! NSRegularExpression(pattern: " (\(attrs))=\"[^\"]*\"")
            var out = sp
            for m in tag.matches(in: sp, range: NSRange(sp.startIndex..., in: sp)).reversed() {
                let t = String(sp[Range(m.range, in: sp)!])
                let c = attr.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
                out.replaceSubrange(Range(m.range, in: out)!, with: c)
            }
            return out
        }
        for name in pkg.parts.keys.sorted() {
            let x = String(decoding: pkg.parts[name]!, as: UTF8.self)
            if name.hasPrefix("ppt/slides/slide"), name.hasSuffix(".xml") {
                pkg.parts[name] = Data(titles(x) { strip($0, tags: "rPr|endParaRPr", attrs: "sz|b|i|u|strike") }.utf8)
            } else if name.hasPrefix("ppt/slideLayouts/slideLayout"), name.hasSuffix(".xml"), name != "ppt/slideLayouts/slideLayout1.xml" {
                pkg.parts[name] = Data(titles(x) { strip($0, tags: "defRPr", attrs: "sz|b|i") }.utf8)
            }
        }
        return try Zip.write(pkg.parts.sorted { $0.key < $1.key }.map { ZipEntry(name: $0.key, data: $0.value) })
    }

    private func _open(_ data: Data) throws -> DeckController {
        let (state, theme, pkg) = try Pptx.read(data)
        let d = DeckController()
        d.load(state, theme: theme, package: pkg)
        return d
    }

    /// The run properties written on each slide's title (rPr and endParaRPr tags).
    private func _slideTitleRuns(_ data: Data) throws -> [String: [String]] {
        let p = PptxPackage(try Zip.read(data))
        var out: [String: [String]] = [:]
        let re = try NSRegularExpression(pattern: "<a:(rPr|endParaRPr)\\b[^>]*>")
        let sps = try NSRegularExpression(pattern: "<p:sp>.*?</p:sp>", options: [.dotMatchesLineSeparators])
        for (name, bytes) in p.parts where name.hasPrefix("ppt/slides/slide") && name.hasSuffix(".xml") {
            let x = String(decoding: bytes, as: UTF8.self)
            for m in sps.matches(in: x, range: NSRange(x.startIndex..., in: x)) {
                let t = String(x[Range(m.range, in: x)!])
                guard t.range(of: "type=\"title\"") != nil || t.range(of: "type=\"ctrTitle\"") != nil else { continue }
                out[name, default: []] += re.matches(in: t, range: NSRange(t.startIndex..., in: t)).map { String(t[Range($0.range, in: t)!]) }
            }
        }
        return out
    }

    private func _assertUnpinned(_ data: Data, _ what: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let runs = try _slideTitleRuns(data)
        XCTAssertFalse(runs.isEmpty, what, file: file, line: line)
        for (name, tags) in runs {
            for t in tags {
                XCTAssertNil(t.range(of: " sz=\""), "\(what): \(name) \(t)", file: file, line: line)
                XCTAssertNil(t.range(of: " i=\""), "\(what): \(name) \(t)", file: file, line: line)
            }
        }
    }

    /// Opening and saving a deck does not write the title's size or italic onto slides that never had them:
    /// a run that pins them stops following the master and layout in PowerPoint.
    func testPlainSaveKeepsSlideTitlesInheriting() throws {
        let clean = try _cleanTitleDeck()
        try _assertUnpinned(clean, "input")
        try _assertUnpinned(try Pptx.write(try _open(clean)), "plain save")
    }

    /// A master title change through the view's font controls reaches the master's title style, and the
    /// slides and unpinned layouts keep inheriting it.
    /// A font or colour set on the master title shows on its layouts at once (their thumbnails and pages), not only
    /// after the next whole-deck action; one undo takes the master and its layouts back together.
    func testMasterTitleLookReachesLayoutsAtOnce() throws {
        let d = try _open(try _cleanTitleDeck())
        try d.enterMasterView()
        let master = d.slides.firstIndex { $0.masterRole?.kind == .master }!
        let layout = try XCTUnwrap(d.slides.indices.first { i in
            d.slides[i].masterRole?.kind == .layout && d.slides[i].shapes.contains { $0.phType == "title" }
        })
        func layoutTitle() -> CharStyle? {
            d.slides[layout].shapes.first { $0.phType == "title" }?.text?.document.paragraphs.first?.runs.first?.style
        }
        let was = try XCTUnwrap(layoutTitle())
        XCTAssertNotEqual(was.fontFamily, "Georgia")
        d.select(master)
        let t = d.currentSlide.shapes.first { $0.phType == "title" }!
        d.beginTextSession()
        _selectFirstParagraph(t)
        t.text?.setFontFamily("Georgia")
        t.text?.applyCharStyle { $0.color = Color(0xFFC0_0000) }
        XCTAssertEqual(layoutTitle()?.fontFamily, "Georgia", "the layout follows while the master is still being edited")
        XCTAssertEqual(layoutTitle()?.color.map { PptxText.hex($0) }, "C00000")
        XCTAssertTrue(d.currentSlide.shapes.contains { $0 === t }, "the master page keeps its shapes")
        d.endTextSession()
        d.undo()
        XCTAssertEqual(layoutTitle()?.fontFamily, was.fontFamily)
        XCTAssertEqual(layoutTitle()?.color, was.color)
        d.redo()
        XCTAssertEqual(layoutTitle()?.fontFamily, "Georgia")
        try d.closeMasterView()
        let p = PptxPackage(try Zip.read(try Pptx.write(d)))
        let m = XNode.parse(p.parts["ppt/slideMasters/slideMaster1.xml"]!)!
        let tl = m.first("p:txStyles")!.first("p:titleStyle")!.first("a:lvl1pPr")!.first("a:defRPr")!
        XCTAssertEqual(tl.first("a:latin")?["typeface"], "Georgia")
    }

    func testMasterTitleChangeReachesSlides() throws {
        let d = try _open(try _cleanTitleDeck())
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        let t = d.currentSlide.shapes.first { $0.phType == "title" }!
        _selectFirstParagraph(t)
        t.text?.setFontSize(40)
        t.text?.toggleItalic()
        try d.closeMasterView()
        let out = try Pptx.write(d)
        try _assertUnpinned(out, "after the master edit")
        let p = PptxPackage(try Zip.read(out))
        let m = XNode.parse(p.parts["ppt/slideMasters/slideMaster1.xml"]!)!
        let tl = m.first("p:txStyles")!.first("p:titleStyle")!.first("a:lvl1pPr")!.first("a:defRPr")!
        XCTAssertEqual(tl["sz"], "4000")
        XCTAssertEqual(tl["i"], "1")
        let l2 = String(decoding: p.parts["ppt/slideLayouts/slideLayout2.xml"]!, as: UTF8.self)
        XCTAssertNil(l2.range(of: "sz=\"4400\""))
    }

    /// A new deck's slides say nothing of their own size, bold or italic, and its title layouts leave the size
    /// to the master (Title Slide keeps its own 60, as PowerPoint's), so a master title change reaches them.
    func testNewDeckFollowsTheMaster() throws {
        let fresh = DeckController()
        fresh.newDeck()
        fresh.addSlide(.titleAndContent)
        for slide in fresh.slides {
            for sh in slide.shapes where sh.phType == "title" || sh.role == .ctrTitle || sh.role == .title {
                sh.text?.load(RichDocument(paragraphs: [RichParagraph(text: "Hello")]))
            }
        }
        let first = try Pptx.write(fresh)
        try _assertUnpinned(first, "a new deck")
        let p1 = PptxPackage(try Zip.read(first))
        for k in p1.parts.keys where k.hasPrefix("ppt/slideLayouts/slideLayout") && k.hasSuffix(".xml") {
            let x = String(decoding: p1.parts[k]!, as: UTF8.self)
            XCTAssertNil(x.range(of: "sz=\"4400\""), k)
        }
        let d = try _open(first)
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        let t = d.currentSlide.shapes.first { $0.phType == "title" }!
        _selectFirstParagraph(t)
        t.text?.setFontSize(40)
        t.text?.toggleItalic()
        try d.closeMasterView()
        let out = try Pptx.write(d)
        try _assertUnpinned(out, "a new deck after the master edit")
        let p = PptxPackage(try Zip.read(out))
        _checkXML(p)
        let m = XNode.parse(p.parts["ppt/slideMasters/slideMaster1.xml"]!)!
        let tl = m.first("p:txStyles")!.first("p:titleStyle")!.first("a:lvl1pPr")!.first("a:defRPr")!
        XCTAssertEqual(tl["sz"], "4000")
        XCTAssertEqual(tl["i"], "1")
    }

    /// A new deck as PowerPoint's: text typed in a Comparison heading is bold (so the slide writes no b="0"
    /// against its bold layout), and the title slide's subtitle is the theme's grey, on screen and in the layout.
    func testNewDeckComparisonHeadingBoldAndSubtitleGrey() throws {
        let fresh = DeckController()
        fresh.newDeck()
        fresh.addSlide(.comparison)
        let sub = try XCTUnwrap(fresh.slides[0].shapes.first { $0.phType == "subTitle" })
        XCTAssertEqual(sub.textTheme?.textColor, fresh.theme.subtle)
        let head = try XCTUnwrap(fresh.slides[1].shapes.first { $0.phIdx == "1" })
        head.text?.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        head.text?.insertText("Left")
        XCTAssertEqual(head.text?.document.paragraphs[0].runs.first?.style.bold, true)
        let out = try Pptx.write(fresh)
        let p = PptxPackage(try Zip.read(out))
        let slide = String(decoding: p.parts["ppt/slides/slide2.xml"]!, as: UTF8.self)
        XCTAssertNil(slide.range(of: " b=\"0\""), "the heading inherits its layout's bold")
        let title = p.parts.keys.sorted().map { String(decoding: p.parts[$0]!, as: UTF8.self) }
            .first { $0.range(of: "type=\"title\"") != nil && $0.range(of: "<p:cSld name=\"Title Slide\"") != nil }
        let subSp = try XCTUnwrap(title?.components(separatedBy: "<p:sp>").first { $0.range(of: "type=\"subTitle\"") != nil })
        XCTAssertNotNil(subSp.range(of: "<a:lumMod val=\"65000\"/><a:lumOff val=\"35000\"/>"), "the subtitle's layout is grey")
    }

    /// The title and body run tags (rPr, endParaRPr) of one part.
    private func _placeholderRuns(_ data: Data, _ part: String, only type: String? = nil) throws -> [String] {
        let p = PptxPackage(try Zip.read(data))
        var x = String(decoding: try XCTUnwrap(p.parts[part], part), as: UTF8.self)
        if let type {
            let sp = try NSRegularExpression(pattern: "<p:sp>.*?</p:sp>", options: [.dotMatchesLineSeparators])
            x = sp.matches(in: x, range: NSRange(x.startIndex..., in: x)).map { String(x[Range($0.range, in: x)!]) }
                .filter { $0.range(of: "type=\"\(type)\"") != nil || $0.range(of: "type=\"ctr\(type.capitalized)\"") != nil }
                .joined()
        }
        let re = try NSRegularExpression(pattern: "<a:(rPr|endParaRPr)\\b[^>]*>")
        return re.matches(in: x, range: NSRange(x.startIndex..., in: x)).map { String(x[Range($0.range, in: x)!]) }
    }

    /// Duplicate Layout and Duplicate Slide copy the shapes' own XML, as PowerPoint does: the copies' titles
    /// keep inheriting (no size or italic of their own), and the duplicated layout keeps its own 60 pt.
    func testDuplicatesKeepInheriting() throws {
        let d = try _open(try _cleanTitleDeck())
        d.select(1)
        d.duplicateSlide(1)
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .layout }!)
        d.duplicateLayout()
        let name = d.masterPage!.name
        try d.closeMasterView()
        let out = try Pptx.write(d)
        try _assertUnpinned(out, "after duplicating")
        let p = PptxPackage(try Zip.read(out))
        let part = try XCTUnwrap(p.parts.keys.sorted().first { k in
            k.hasPrefix("ppt/slideLayouts/slideLayout") && k.hasSuffix(".xml")
                && String(decoding: p.parts[k]!, as: UTF8.self).contains("name=\"\(name)\"") })
        // The title's runs: the sample's date, footer and number placeholders carry their own 12 pt in the original too.
        let tags = try _placeholderRuns(out, part, only: "title")
        XCTAssertFalse(tags.isEmpty)
        for t in tags { XCTAssertNil(t.range(of: " i=\""), t); XCTAssertNil(t.range(of: " sz=\""), t) }
        XCTAssertTrue(String(decoding: p.parts[part]!, as: UTF8.self).contains("<a:defRPr sz=\"6000\"/>"))
    }

    /// Insert Layout and Insert Placeholder make placeholders that follow the master: shown in its current
    /// look, saved with no size, italic, colour or font of their own.
    func testInsertedLayoutFollowsTheMaster() throws {
        let d = try _open(try _cleanTitleDeck())
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        let t = d.currentSlide.shapes.first { $0.phType == "title" }!
        _selectFirstParagraph(t)
        t.text?.setFontSize(40)
        t.text?.toggleItalic()
        d.insertLayout()
        d.insertMasterPlaceholder("body")
        let title = try XCTUnwrap(d.currentSlide.shapes.first { $0.phType == "title" })
        XCTAssertEqual(title.textTheme?.fontSize, 40)
        XCTAssertEqual(title.text?.document.paragraphs.first?.runs.first?.style.italic, true)
        let name = d.masterPage!.name
        try d.closeMasterView()
        let out = try Pptx.write(d)
        let p = PptxPackage(try Zip.read(out))
        _checkXML(p)
        let part = try XCTUnwrap(p.parts.keys.sorted().first { k in
            k.hasPrefix("ppt/slideLayouts/slideLayout") && k.hasSuffix(".xml")
                && String(decoding: p.parts[k]!, as: UTF8.self).contains("name=\"\(name)\"") })
        let tags = try _placeholderRuns(out, part)
        XCTAssertGreaterThanOrEqual(tags.count, 2)
        for t in tags {
            for attr in [" sz=\"", " i=\"", " b=\""] { XCTAssertNil(t.range(of: attr), t) }
        }
        let x = String(decoding: p.parts[part]!, as: UTF8.self)
        XCTAssertNil(x.range(of: "<a:latin typeface=\"Calibri"), "a new layout names no font of its own")
        XCTAssertNil(x.range(of: "<a:rPr lang=\"en-US\" dirty=\"0\"><a:solidFill>"), "nor a colour")
    }

    /// Typing in a slide title writes the new text with the run's own properties, not the resolved ones.
    func testTypingInTitleKeepsItInheriting() throws {
        let d = try _open(try _cleanTitleDeck())
        let i = d.slides.firstIndex { $0.shapes.contains { $0.phType == "title" } }!
        d.select(i)
        let t = d.currentSlide.shapes.first { $0.phType == "title" }!
        t.text?.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
        t.text?.insertText("New ")
        try _assertUnpinned(try Pptx.write(d), "after typing")
    }

    // PowerPoint check: STARLING_MASTER_IN_OUT writes the clean deck (and STARLING_MASTER_CLEAN the deck
    // before the edit) after the master title is set to 40 pt italic through the view's controls.
    func testWriteMasterTitleCheckDeck() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["STARLING_MASTER_IN_OUT"] else { return }
        let clean = try _cleanTitleDeck()
        if let c = env["STARLING_MASTER_CLEAN"] { try clean.write(to: URL(fileURLWithPath: c)) }
        let d = try _open(clean)
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        let t = d.currentSlide.shapes.first { $0.phType == "title" }!
        _selectFirstParagraph(t)
        t.text?.setFontSize(40)
        t.text?.toggleItalic()
        try d.closeMasterView()
        try Pptx.write(d).write(to: URL(fileURLWithPath: out))
    }

    // PowerPoint check: STARLING_MASTER_DUP_OUT writes the clean deck after Duplicate Slide, Duplicate Layout,
    // Insert Layout with a text placeholder, and the master title set to 40 pt italic.
    func testWriteDuplicateCheckDeck() throws {
        guard let out = ProcessInfo.processInfo.environment["STARLING_MASTER_DUP_OUT"] else { return }
        let d = try _open(try _cleanTitleDeck())
        d.select(1)
        d.duplicateSlide(1)
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        let t = d.currentSlide.shapes.first { $0.phType == "title" }!
        _selectFirstParagraph(t)
        t.text?.setFontSize(40)
        t.text?.toggleItalic()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .layout }!)
        d.duplicateLayout()
        d.insertLayout()
        d.insertMasterPlaceholder("body")
        try d.closeMasterView()
        try Pptx.write(d).write(to: URL(fileURLWithPath: out))
    }

    // PowerPoint check: STARLING_NEWDECK_DIR gets new-deck.pptx (a new deck: title slide, Title and Content, Section
    // Header, Two Content, Comparison, with text) and new-deck-master.pptx (the same after the master title is set
    // to 40 pt italic in Slide Master view).
    func testWriteNewDeckCheckDeck() throws {
        guard let dir = ProcessInfo.processInfo.environment["STARLING_NEWDECK_DIR"] else { return }
        let fresh = DeckController()
        fresh.newDeck()
        for k in [SlideLayoutKind.titleAndContent, .sectionHeader, .twoContent, .comparison] { fresh.addSlide(k) }
        for (i, slide) in fresh.slides.enumerated() {
            for (j, sh) in slide.shapes.enumerated() where sh.phType != "dt" && sh.phType != "ftr" && sh.phType != "sldNum" {
                sh.text?.moveTo(RichPosition(paragraph: 0, offset: 0), extend: false)
                sh.text?.insertText("Slide \(i + 1) text \(j + 1)")
            }
        }
        let first = try Pptx.write(fresh)
        try first.write(to: URL(fileURLWithPath: dir + "/new-deck.pptx"))
        let d = try _open(first)
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        let t = d.currentSlide.shapes.first { $0.phType == "title" }!
        _selectFirstParagraph(t)
        t.text?.setFontSize(40)
        t.text?.toggleItalic()
        try d.closeMasterView()
        try Pptx.write(d).write(to: URL(fileURLWithPath: dir + "/new-deck-master.pptx"))
    }

    // Corpus count: STARLING_PIN_DIR (decks) to STARLING_PIN_OUT, one row per deck: the run tags on its slides
    // that state sz, b or i, in the file and after a plain open and save.
    func testCountPinnedRunsAfterPlainSave() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["STARLING_PIN_DIR"], let outPath = env["STARLING_PIN_OUT"] else { return }
        let re = try NSRegularExpression(pattern: "<a:(rPr|endParaRPr)\\b[^>]*>")
        func count(_ data: Data) throws -> (Int, Int) {
            let p = PptxPackage(try Zip.read(data))
            var tags = 0, pinned = 0
            for name in p.parts.keys.sorted() where name.hasPrefix("ppt/slides/slide") && name.hasSuffix(".xml") {
                let x = String(decoding: p.parts[name]!, as: UTF8.self)
                for m in re.matches(in: x, range: NSRange(x.startIndex..., in: x)) {
                    let t = String(x[Range(m.range, in: x)!])
                    tags += 1
                    if t.range(of: " sz=\"") != nil || t.range(of: " b=\"") != nil || t.range(of: " i=\"") != nil { pinned += 1 }
                }
            }
            return (tags, pinned)
        }
        var rows = ["deck\ttags_in\tpinned_in\ttags_out\tpinned_out"]
        for f in try FileManager.default.contentsOfDirectory(atPath: dir).sorted() where f.hasSuffix(".pptx") {
            let data = try Data(contentsOf: URL(fileURLWithPath: dir + "/" + f))
            guard let a = try? count(data), let (state, theme, pkg) = try? Pptx.read(data) else { continue }
            let d = DeckController()
            d.load(state, theme: theme, package: pkg)
            guard let out = try? Pptx.write(d), let b = try? count(out) else { rows.append("\(f)\t\(a.0)\t\(a.1)\tERR\tERR"); continue }
            rows.append("\(f)\t\(a.0)\t\(a.1)\t\(b.0)\t\(b.1)")
        }
        try (rows.joined(separator: "\n") + "\n").write(toFile: outPath, atomically: true, encoding: .utf8)
    }

    // MARK: S-LA-2: the rest of the Slide Master tab

    /// The first layout's page selected; returns its part.
    private func _firstLayout(_ d: DeckController) -> String {
        let i = d.slides.firstIndex { $0.masterRole?.kind == .layout }!
        d.select(i)
        return d.slides[i].masterRole!.part
    }

    private func _phs(_ p: PptxPackage, _ part: String) -> [XNode] {
        guard let x = p.xml(part) else { return [] }
        var out: [XNode] = []
        func walk(_ n: XNode) { if n.name == "p:ph" { out.append(n) }; n.children.forEach(walk) }
        walk(x)
        return out
    }

    func testHideBackgroundGraphicsOnALayoutSaves() throws {
        let d = try _deck()
        try d.enterMasterView()
        let part = _firstLayout(d)
        d.setHideBackgroundGraphics(true)
        try d.closeMasterView()
        var (_, p) = try _reopen(d)
        _checkXML(p)
        XCTAssertEqual(p.xml(part)?["showMasterSp"], "0")
        try d.enterMasterView()
        _ = _firstLayout(d)
        XCTAssertTrue(d.currentSlide.hideMasterShapes, "the view reads the layout's setting back")
        d.setHideBackgroundGraphics(false)
        try d.closeMasterView()
        (_, p) = try _reopen(d)
        XCTAssertNil(p.xml(part)?["showMasterSp"])
    }

    func testTitleAndFootersCheckBoxes() throws {
        let d = try _deck()
        try d.enterMasterView()
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .master }!)
        XCTAssertFalse(d.layoutHasTitle, "the master is not a layout")
        let part = _firstLayout(d)
        XCTAssertTrue(d.layoutHasTitle)
        d.setLayoutTitle(false)
        XCTAssertFalse(d.layoutHasTitle)
        d.setLayoutFooters(false)
        XCTAssertFalse(d.layoutHasFooters)
        try d.closeMasterView()
        var (_, p) = try _reopen(d)
        var types = _phs(p, part).compactMap { $0["type"] }
        XCTAssertFalse(types.contains("title") || types.contains("ctrTitle"), "\(types)")
        XCTAssertFalse(types.contains("dt") || types.contains("ftr") || types.contains("sldNum"), "\(types)")
        try d.enterMasterView()
        _ = _firstLayout(d)
        d.setLayoutTitle(true)
        d.setLayoutFooters(true)
        XCTAssertTrue(d.layoutHasTitle && d.layoutHasFooters)
        try d.closeMasterView()
        (_, p) = try _reopen(d)
        _checkXML(p)
        types = _phs(p, part).compactMap { $0["type"] }
        for t in ["title", "dt", "ftr", "sldNum"] { XCTAssertEqual(types.filter { $0 == t }.count, 1, "\(t) in \(types)") }
    }

    func testVerticalAndIconPlaceholders() throws {
        let d = try _deck()
        try d.enterMasterView()
        let part = _firstLayout(d)
        for k in ["objVert", "bodyVert", "chart", "tbl", "dgm", "media", "clipArt"] { d.insertMasterPlaceholder(k) }
        try d.closeMasterView()
        let (_, p) = try _reopen(d)
        _checkXML(p)
        let phs = _phs(p, part)
        let vert = phs.filter { $0["orient"] == "vert" }
        XCTAssertEqual(vert.count, 2)
        XCTAssertEqual(vert.compactMap { $0["type"] }, ["body"], "Content (Vertical) has no type, Text (Vertical) is a body")
        for t in ["chart", "tbl", "dgm", "media", "clipArt"] { XCTAssertTrue(phs.contains { $0["type"] == t }, t) }
        let text = String(decoding: p.parts[part]!, as: UTF8.self)
        XCTAssertEqual(text.components(separatedBy: "vert=\"eaVert\"").count - 1, 2, "both vertical placeholders set their text in upright columns")
        // Each new placeholder has its own idx.
        let idx = phs.compactMap { $0["idx"] }
        XCTAssertEqual(Set(idx).count, idx.count)
    }

    // Themes, Colors, Fonts and Slide Size on the Slide Master tab change the whole deck, as in PowerPoint:
    // the theme part and the slide size reach the file, and the view stays open on the same page.
    func testThemeFromMasterViewReachesFile() throws {
        let d = try _deck()
        try d.enterMasterView()
        d.select(1)
        let slate = DeckTheme.presets.first { $0.name == "Slate" }!
        d.applyTheme(slate)
        XCTAssertTrue(d.inMasterView)
        XCTAssertEqual(d.current, 1)
        try d.closeMasterView()
        XCTAssertEqual(d.theme.headingFont, slate.headingFont)
        let (_, p) = try _reopen(d)
        let theme = p.parts.keys.first { $0.hasPrefix("ppt/theme/theme") }.flatMap { p.parts[$0] }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        XCTAssertTrue(theme.containsSubstring(slate.headingFont), "theme part keeps the old fonts")
        _checkXML(p)
        // The slides take the theme too, as when it is picked in Normal view. (A reopened deck may write its
        // attributes in another order, so the parsed XML is compared.)
        func canon(_ n: XNode) -> String {
            "<\(n.name) \(n.attrs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))>\(n.text)"
                + n.children.map(canon).joined() + "</>"
        }
        let n = try _deck()
        n.applyTheme(slate)
        let (_, pn) = try _reopen(n)
        let slides = pn.parts.keys.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
        XCTAssertFalse(slides.isEmpty)
        for k in slides {
            XCTAssertEqual(p.parts[k].flatMap { XNode.parse($0) }.map(canon), pn.parts[k].flatMap { XNode.parse($0) }.map(canon), k)
        }
    }

    func testSlideSizeFromMasterViewMatchesNormalView() throws {
        let a = try _deck(), b = try _deck()
        try a.enterMasterView()
        a.setSlideSize(Size(720, 540))
        XCTAssertTrue(a.inMasterView)
        try a.closeMasterView()
        b.setSlideSize(Size(720, 540))
        let (_, pa) = try _reopen(a), (_, pb) = try _reopen(b)
        let pres = String(decoding: pa.parts["ppt/presentation.xml"] ?? Data(), as: UTF8.self)
        XCTAssertTrue(pres.containsSubstring("cx=\"9144000\" cy=\"6858000\""), "sldSz not written")
        // Masters and layouts scaled once, exactly as the same change made in Normal view. (Master view
        // writes an edited page in its own form, so the positions and sizes are compared, not the bytes.)
        func boxes(_ p: PptxPackage, _ k: String) -> [String] {
            guard let x = p.parts[k].flatMap({ XNode.parse($0) }) else { return [] }
            var out: [String] = []
            func walk(_ n: XNode) {
                if n.name == "a:off" || n.name == "a:ext" { out.append("\(n.name) \(n["x"] ?? n["cx"] ?? "") \(n["y"] ?? n["cy"] ?? "")") }
                n.children.forEach(walk)
            }
            walk(x)
            return out
        }
        let layouts = pa.parts.keys.filter { $0.hasPrefix("ppt/slideLayouts/slideLayout") && $0.hasSuffix(".xml") }
        XCTAssertFalse(layouts.isEmpty)
        for k in layouts { XCTAssertEqual(boxes(pa, k), boxes(pb, k), k) }
    }

    // Insert Slide Master: a second master with its own theme part and layouts, listed in the presentation and
    // preserved, as PowerPoint writes it; slides keep their own master.
    func testInsertSlideMaster() throws {
        let d = try _deck()
        let slidesBefore = d.slides.count
        try d.enterMasterView()
        let pages = d.slides.count
        d.insertSlideMaster()
        XCTAssertEqual(d.slides.count, pages + 7)
        XCTAssertEqual(d.masterPage?.kind, .master)
        XCTAssertTrue(d.masterPreserved)
        try d.closeMasterView()
        XCTAssertEqual(d.slides.count, slidesBefore)
        let (_, p) = try _reopen(d)
        _checkXML(p)
        let masters = p.parts.keys.filter { $0.hasPrefix("ppt/slideMasters/slideMaster") && $0.hasSuffix(".xml") }.sorted()
        XCTAssertEqual(masters.count, 2)
        let pres = String(decoding: p.parts["ppt/presentation.xml"] ?? Data(), as: UTF8.self)
        XCTAssertEqual(pres.components(separatedBy: "<p:sldMasterId ").count - 1, 2)
        guard let m2 = masters.last, let x = p.xml(m2) else { return XCTFail("no second master") }
        XCTAssertEqual(x["preserve"], "1")
        let rels = p.rels(m2)
        let layouts = rels.filter { $0.kind == "slideLayout" }.map(\.target)
        XCTAssertEqual(layouts.count, 6)
        XCTAssertEqual(x.first("p:sldLayoutIdLst")?.all("p:sldLayoutId").count, 6)
        let theme = rels.first { $0.kind == "theme" }?.target ?? ""
        XCTAssertNotNil(p.parts[theme])
        XCTAssertNotEqual(theme, p.rels(masters[0]).first { $0.kind == "theme" }?.target)
        // Each new layout names the new master and its own kind.
        XCTAssertEqual(layouts.compactMap { p.xml($0)?["type"] }, ["title", "obj", "secHead", "twoObj", "titleOnly", "blank"])
        for l in layouts { XCTAssertEqual(p.rels(l).first { $0.kind == "slideMaster" }?.target, m2) }
        // Read back into Master view: two masters, the new one named and with its layouts.
        try d.enterMasterView()
        XCTAssertEqual(d.slides.filter { $0.masterRole?.kind == .master }.map { $0.masterRole!.name }.last, "Custom Design")
        XCTAssertEqual(d.slides.filter { $0.masterRole?.kind == .layout }.count, pages - 1 + 6)
    }

    func testPreserveToggle() throws {
        let d = try _deck()
        try d.enterMasterView()
        XCTAssertFalse(d.masterPreserved)
        d.setMasterPreserve(true)
        try d.closeMasterView()
        let (_, p) = try _reopen(d)
        let m = p.parts.keys.first { $0.hasPrefix("ppt/slideMasters/slideMaster") && $0.hasSuffix(".xml") }!
        XCTAssertEqual(p.xml(m)?["preserve"], "1")
        try d.enterMasterView()
        XCTAssertTrue(d.masterPreserved)
    }

    // Master Layout on a master puts back a deleted footer placeholder, with the master's own frame and look.
    func testMasterLayoutRestoresPlaceholder() throws {
        let d = try _deck()
        try d.enterMasterView()
        d.select(0)
        XCTAssertEqual(d.masterPage?.kind, .master)
        XCTAssertTrue(d.masterHasPlaceholder("ftr"))
        d.restoreMasterPlaceholder("ftr")
        XCTAssertEqual(d.currentSlide.shapes.filter { $0.phType == "ftr" }.count, 1, "a present one is not doubled")
        d.currentSlide.shapes.removeAll { $0.phType == "ftr" }
        XCTAssertFalse(d.masterHasPlaceholder("ftr"))
        d.restoreMasterPlaceholder("ftr")
        XCTAssertTrue(d.masterHasPlaceholder("ftr"))
        try d.closeMasterView()
        let (_, p) = try _reopen(d)
        let m = p.parts.keys.first { $0.hasPrefix("ppt/slideMasters/slideMaster") && $0.hasSuffix(".xml") }!
        XCTAssertEqual(_phs(p, m).filter { $0["type"] == "ftr" }.count, 1)
        // A layout page offers nothing.
        try d.enterMasterView()
        d.select(1)
        XCTAssertFalse(d.masterHasPlaceholder("title"))
        let n = d.currentSlide.shapes.count
        d.restoreMasterPlaceholder("title")
        XCTAssertEqual(d.currentSlide.shapes.count, n)
    }

    // An edited layout page keeps its placeholders' p:ph attributes (sz="quarter" on the footers,
    // hasCustomPrompt), which Master view used to drop when it wrote the page back.
    func testEditedLayoutKeepsPhSize() throws {
        let d = try _deck()
        let (_, p0) = try _reopen(d)
        try d.enterMasterView()
        let part = _firstLayout(d)
        let before = _phs(p0, part)
        XCTAssertGreaterThan(before.filter { $0["sz"] != nil }.count, 0, "the sample's layout has sized footers")
        let s = d.currentSlide.shapes.first { $0.phType == "title" || $0.phType == "ctrTitle" }!
        d.selection = [s]
        d.nudgeSelection(dx: 10, dy: 0)
        try d.closeMasterView()
        let after = _phs(try _reopen(d).1, part)
        XCTAssertEqual(after.map { $0["sz"] ?? "-" }, before.map { $0["sz"] ?? "-" })
        XCTAssertEqual(after.map { $0["hasCustomPrompt"] ?? "-" }, before.map { $0["hasCustomPrompt"] ?? "-" })
    }

    /// Design's Fonts from Slide Master is one undo step in the view (it closes and reopens the view underneath).
    func testFontsInMasterViewUndo() throws {
        let d = try _deck()
        let face = d.theme.headingFont
        let set = try XCTUnwrap(ThemeFontSet.builtIn.first { $0.heading != face })
        try d.enterMasterView()
        let page = d.current
        d.applyFontSet(set)
        XCTAssertTrue(d.inMasterView)
        XCTAssertEqual(d.theme.headingFont, set.heading)
        XCTAssertTrue(d.canUndo, "the Fonts change can be undone")
        d.undo()
        XCTAssertTrue(d.inMasterView, "undo stays in the view")
        XCTAssertEqual(d.theme.headingFont, face)
        XCTAssertEqual(d.current, page)
        d.redo()
        XCTAssertTrue(d.inMasterView)
        XCTAssertEqual(d.theme.headingFont, set.heading)
    }

    /// After Close Master View, one undo takes back the visit, and what came before it is still there.
    func testCloseMasterViewKeepsOneHistory() throws {
        let d = try _deck()
        let n = d.slides.count
        d.addSlide(.titleAndContent)
        XCTAssertEqual(d.slides.count, n + 1)
        try d.enterMasterView()
        let before = _layoutNames(d)
        d.select(d.slides.firstIndex { $0.masterRole?.kind == .layout }!)
        d.duplicateLayout()
        XCTAssertEqual(_layoutNames(d).count, before.count + 1)
        try d.closeMasterView()
        XCTAssertFalse(d.inMasterView)
        XCTAssertTrue(d.canUndo, "the master edits can be undone from normal view")
        d.undo()
        XCTAssertFalse(d.inMasterView)
        XCTAssertEqual(d.slides.count, n + 1)
        XCTAssertTrue(d.canRedo)
        d.undo()
        XCTAssertEqual(d.slides.count, n, "the step before the visit still undoes")
        try d.enterMasterView()
        XCTAssertEqual(_layoutNames(d), before, "the duplicate is gone")
        try d.closeMasterView()
        XCTAssertFalse(d.canUndo, "a visit with no edit is not a step")
    }
}
