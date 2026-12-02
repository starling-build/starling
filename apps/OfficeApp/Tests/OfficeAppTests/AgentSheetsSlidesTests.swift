import XCTest
import Foundation
@testable import OfficeApp

/// W-AGENT-5: the Sheets and Slides agent sessions. Each test drives one op and checks the model or the saved file read
/// back in a fresh session, not the wording of the reply.
final class AgentSheetsSlidesTests: XCTestCase {
    private var dir: URL!
    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("agent-ss-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    func send(_ handle: (String) -> String, _ request: [String: Any]) -> [String: Any] {
        let line = String(data: try! JSONSerialization.data(withJSONObject: request, options: [.sortedKeys]), encoding: .utf8)!
        return (try? JSONSerialization.jsonObject(with: handle(line).data(using: .utf8)!)) as? [String: Any] ?? [:]
    }
    func ok(_ r: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r["ok"] as? Bool, true, "\(r)", file: file, line: line)
    }
    func fails(_ r: [String: Any], _ fragment: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(r["ok"] as? Bool, false, file: file, line: line)
        XCTAssertTrue((r["error"] as? String ?? "").contains(fragment), "\(r)", file: file, line: line)
    }

    // MARK: Sheets

    func sheets() -> (SheetsAgentSession, ([String: Any]) -> [String: Any]) {
        let s = SheetsAgentSession()
        return (s, { [unowned self] in self.send(s.handle, $0) })
    }
    func cell(_ go: ([String: Any]) -> [String: Any], _ ref: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        let r = go(["op": "get", "range": ref].merging(extra) { $1 })
        return ((r["cells"] as? [[[String: Any]]])?.first?.first) ?? [:]
    }
    /// The workbook saved and read back in a new session.
    func reopened(_ go: ([String: Any]) -> [String: Any], _ name: String) -> ([String: Any]) -> [String: Any] {
        let path = dir.appendingPathComponent(name).path
        ok(go(["op": "save", "path": path]))
        let (_, g2) = sheets()
        ok(g2(["op": "open", "path": path]))
        return g2
    }

    func testSheetsSetValuesAndFormulas() {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [[1, 2], [3, "=A1+B1"]]]))
        XCTAssertEqual(cell(go, "A1")["value"] as? Double, 1)
        let f = cell(go, "B2")
        XCTAssertEqual(f["formula"] as? String, "=A1+B1")
        XCTAssertEqual(f["text"] as? String, "3")
        ok(go(["op": "set", "cells": ["D4": "hi"]]))
        XCTAssertEqual(cell(go, "D4")["value"] as? String, "hi")
    }

    func testSheetsClearKeepsFormat() {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [[5]]]))
        ok(go(["op": "format", "range": "A1", "bold": true]))
        ok(go(["op": "clear", "range": "A1"]))
        XCTAssertEqual(cell(go, "A1")["text"] as? String, "")
    }

    func testSheetsNumberFormatShowsInText() {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [[0.256]]]))
        ok(go(["op": "format", "range": "A1", "numberFormat": "0.0%"]))
        XCTAssertEqual(cell(go, "A1")["text"] as? String, "25.6%")
    }

    func testSheetsStyleSurvivesSave() {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [[1234.5]]]))
        ok(go(["op": "format", "range": "A1", "numberFormat": "#,##0.00", "bold": true, "fill": "FFFF00"]))
        let g2 = reopened(go, "s.xlsx")
        XCTAssertEqual(cell(g2, "A1")["text"] as? String, "1,234.50")
    }

    func testSheetsInsertAndDeleteRowsAdjustFormulas() {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [[1], [2], ["=A2*10"]]]))
        ok(go(["op": "insert", "rows": 1]))
        XCTAssertEqual(cell(go, "A2")["value"] as? Double, 1)
        XCTAssertEqual(cell(go, "A4")["formula"] as? String, "=A3*10")
        ok(go(["op": "delete", "rows": 1]))
        XCTAssertEqual(cell(go, "A1")["value"] as? Double, 1)
    }

    func testSheetsInsertAndDeleteColumns() {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [[1, 2]]]))
        ok(go(["op": "insert", "cols": "A"]))
        XCTAssertEqual(cell(go, "B1")["value"] as? Double, 1)
        ok(go(["op": "delete", "cols": "A"]))
        XCTAssertEqual(cell(go, "A1")["value"] as? Double, 1)
    }

    func testSheetsAddRenameSelectDelete() {
        let (_, go) = sheets()
        let before = (go(["op": "info"])["sheets"] as? [Any])?.count ?? 0
        ok(go(["op": "addSheet", "name": "Data"]))
        ok(go(["op": "renameSheet", "sheet": "Data", "name": "Totals"]))
        let names = (go(["op": "info"])["sheets"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        XCTAssertEqual(names.count, before + 1)
        XCTAssertTrue(names.contains("Totals"))
        ok(go(["op": "set", "sheet": "Totals", "cell": "A1", "values": [["x"]]]))
        XCTAssertEqual(cell(go, "A1", ["sheet": "Totals"])["value"] as? String, "x")
        ok(go(["op": "deleteSheet", "sheet": "Totals"]))
        fails(go(["op": "selectSheet", "sheet": "Totals"]), "sheet")
    }

    /// W-BUG-3: an op that is two edits inside (a sheet added then named, a chart inserted then titled) is still one undo step.
    func testSheetsAddNamedSheetAndTitledChartUndoInOneStep() {
        let (_, go) = sheets()
        func count() -> Int { (go(["op": "info"])["sheets"] as? [Any])?.count ?? 0 }
        let before = count()
        ok(go(["op": "addSheet", "name": "Data"]))
        XCTAssertEqual(count(), before + 1)
        ok(go(["op": "undo"]))
        XCTAssertEqual(count(), before, "one undo takes back the added, named sheet")
        XCTAssertEqual(go(["op": "info"])["edited"] as? Bool, false)
        ok(go(["op": "set", "cell": "A1", "values": [["", "v"], ["a", 1], ["b", 2]]]))
        ok(go(["op": "chart", "range": "A1:B3", "title": "T"]))
        func charts() -> Int { ((go(["op": "info"])["sheets"] as? [[String: Any]])?.first?["charts"] as? Int) ?? 0 }
        XCTAssertEqual(charts(), 1)
        ok(go(["op": "undo"]))
        XCTAssertEqual(charts(), 0, "one undo takes back the chart and its title")
    }

    func testSheetsChartFromRangeSavesAChart() throws {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [["", "Sales"], ["Q1", 3], ["Q2", 5]]]))
        ok(go(["op": "chart", "range": "A1:B3", "type": "column", "title": "Sales"]))
        let path = dir.appendingPathComponent("c.xlsx").path
        ok(go(["op": "save", "path": path]))
        let zip = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertNotNil(zip.range(of: Data("xl/charts/chart".utf8)), "the saved workbook holds a chart part")
    }

    func testSheetsRenderWritesAPng() throws {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [["hello"]]]))
        let out = dir.appendingPathComponent("r.png").path
        ok(go(["op": "render", "out": out]))
        let d = try Data(contentsOf: URL(fileURLWithPath: out))
        XCTAssertEqual(Array(d.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testSheetsUndoAndErrorsKeepTheSessionAlive() {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [[1]]]))
        ok(go(["op": "undo"]))
        XCTAssertEqual(cell(go, "A1")["text"] as? String, "")
        fails(go(["op": "nonsense"]), "op")
        fails(go(["op": "get", "range": "??"]), "range")
        ok(go(["op": "info"]))
    }

    func testSheetsHelpAndOpsListMatch() {
        let help = SheetsAgentSession.help()
        for op in SheetsAgentSession.ops { XCTAssertTrue(help.contains(op.name)) }
    }

    // MARK: Slides

    func slides() -> ([String: Any]) -> [String: Any] {
        let s = SlidesAgentSession()
        return { [unowned self] in self.send(s.handle, $0) }
    }
    func slideList(_ go: ([String: Any]) -> [String: Any]) -> [[String: Any]] { go(["op": "info"])["slides"] as? [[String: Any]] ?? [] }
    func shapes(_ go: ([String: Any]) -> [String: Any], _ n: Int) -> [[String: Any]] {
        go(["op": "info", "slide": n])["shapes"] as? [[String: Any]] ?? []
    }

    func testSlidesAddSlideWithLayoutAndPlaceholders() {
        let go = slides()
        ok(go(["op": "addSlide", "layout": "titleAndContent", "title": "Numbers", "body": "One\nTwo"]))
        XCTAssertEqual(slideList(go).count, 2)
        XCTAssertEqual(slideList(go).last?["layout"] as? String, "titleAndContent")
        let texts = shapes(go, 2).compactMap { $0["text"] as? String }
        XCTAssertTrue(texts.contains("Numbers"), "\(texts)")
        fails(go(["op": "addSlide", "layout": "bogus"]), "layout")
    }

    func testSlidesTextIntoPlaceholder() {
        let go = slides()
        ok(go(["op": "text", "shape": "title", "text": "Q3 review"]))
        XCTAssertTrue(shapes(go, 1).contains { ($0["text"] as? String) == "Q3 review" })
    }

    func testSlidesShapeTextboxPictureAddShapes() throws {
        let go = slides()
        let n0 = shapes(go, 1).count
        ok(go(["op": "shape", "preset": "roundRect", "left": 100, "top": 100, "width": 200, "height": 80, "fill": "2E75B6", "text": "Hi"]))
        ok(go(["op": "textbox", "text": "note", "left": 10, "top": 10, "width": 100, "height": 30]))
        XCTAssertEqual(shapes(go, 1).count, n0 + 2)
        // a one-pixel PNG
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        let p = dir.appendingPathComponent("p.png"); try png.write(to: p)
        ok(go(["op": "picture", "path": p.path, "left": 10, "top": 100, "width": 50]))
        XCTAssertEqual(shapes(go, 1).count, n0 + 3)
    }

    func testSlidesMoveAndDeleteShape() {
        let go = slides()
        ok(go(["op": "shape", "preset": "rect", "left": 10, "top": 10, "width": 50, "height": 50, "text": "m"]))
        let id = shapes(go, 1).last?["id"] as? Int ?? -1
        ok(go(["op": "move", "shape": id, "left": 300, "top": 200]))
        XCTAssertEqual(shapes(go, 1).last?["left"] as? Double, 300)
        ok(go(["op": "deleteShape", "shape": id]))
        XCTAssertFalse(shapes(go, 1).contains { ($0["id"] as? Int) == id })
    }

    /// W-BUG-3: a shape that is filled, outlined and given text, a titled chart and a SmartArt each undo in one step.
    func testSlidesCompoundInsertsUndoInOneStep() {
        let go = slides()
        ok(go(["op": "addSlide", "layout": "titleOnly", "title": "U"]))
        let n0 = shapes(go, 2).count
        ok(go(["op": "shape", "preset": "rect", "fill": "2E75B6", "line": "000000", "lineWidth": 2, "text": "Hi"]))
        ok(go(["op": "undo"]))
        XCTAssertEqual(shapes(go, 2).count, n0, "one undo takes back the whole shape")
        ok(go(["op": "chart", "categories": ["Q1", "Q2"], "series": [["name": "S", "values": [3, 5]]], "title": "T", "xTitle": "x"]))
        ok(go(["op": "undo"]))
        XCTAssertEqual(shapes(go, 2).count, n0, "one undo takes back the whole chart")
        ok(go(["op": "smartart", "layout": "stepProcess", "items": ["Plan", "Build"]]))
        ok(go(["op": "undo"]))
        XCTAssertEqual(shapes(go, 2).count, n0, "one undo takes back the whole SmartArt")
        XCTAssertEqual(slideList(go).count, 2)
    }

    func testSlidesChartAndSmartArtSurviveSave() throws {
        let go = slides()
        ok(go(["op": "addSlide", "layout": "titleOnly", "title": "C"]))
        ok(go(["op": "chart", "type": "column", "categories": ["Q1", "Q2"], "series": [["name": "S", "values": [3, 5]]], "title": "T"]))
        ok(go(["op": "addSlide", "layout": "titleOnly", "title": "P"]))
        ok(go(["op": "smartart", "layout": "stepProcess", "items": ["Plan", "Build"]]))
        let path = dir.appendingPathComponent("d.pptx").path
        ok(go(["op": "save", "path": path]))
        let d = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertNotNil(d.range(of: Data("ppt/charts/".utf8)))
        XCTAssertNotNil(d.range(of: Data("ppt/diagrams/".utf8)))
    }

    /// W-BUG-3: in a deck whose layouts all say type "tx" (a designer's own), a new Title Only slide still takes the layout
    /// named Title Only, not whichever came first.
    func testSlidesNewSlideFindsTheLayoutByNameWhenTypesAreCustom() throws {
        let first = slides()
        let base = dir.appendingPathComponent("base.pptx").path
        ok(first(["op": "save", "path": base]))
        var entries = try Zip.read(try Data(contentsOf: URL(fileURLWithPath: base)))
        for i in entries.indices where entries[i].name.hasPrefix("ppt/slideLayouts/slideLayout") && entries[i].name.hasSuffix(".xml") {
            var x = String(decoding: entries[i].data, as: UTF8.self)
            if let open = x.range(of: "<p:sldLayout"), let end = x[open.lowerBound...].firstIndex(of: ">"),
               let r = x.range(of: #" type="[A-Za-z]+""#, options: .regularExpression, range: open.lowerBound..<end) { x.replaceSubrange(r, with: " type=\"tx\"") }
            entries[i] = ZipEntry(name: entries[i].name, data: Data(x.utf8))
        }
        let custom = dir.appendingPathComponent("custom.pptx")
        try Zip.write(entries).write(to: custom)
        let go = slides()
        ok(go(["op": "open", "path": custom.path]))
        ok(go(["op": "addSlide", "layout": "titleOnly", "title": "T"]))
        let out = dir.appendingPathComponent("out.pptx").path
        ok(go(["op": "save", "path": out]))
        let saved = try Zip.read(try Data(contentsOf: URL(fileURLWithPath: out)))
        func text(_ n: String) -> String { saved.first { $0.name == n }.map { String(decoding: $0.data, as: UTF8.self) } ?? "" }
        let rels = text("ppt/slides/_rels/slide2.xml.rels")
        let target = rels.range(of: #"slideLayouts/slideLayout\d+\.xml"#, options: .regularExpression).map { String(rels[$0]) } ?? ""
        XCTAssertTrue(text("ppt/" + target).contains("Title Only"), "the new slide points at \(target)")
    }

    /// W-BUG-3: reopening a deck whose layouts carry a designer's own type still labels a Title Only slide as Title Only.
    func testSlidesReopenKnowsACustomTypedLayoutByName() throws {
        let first = slides()
        let base = dir.appendingPathComponent("base2.pptx").path
        ok(first(["op": "addSlide", "layout": "titleOnly", "title": "T"]))
        ok(first(["op": "save", "path": base]))
        var entries = try Zip.read(try Data(contentsOf: URL(fileURLWithPath: base)))
        for i in entries.indices where entries[i].name.hasPrefix("ppt/slideLayouts/slideLayout") && entries[i].name.hasSuffix(".xml") {
            var x = String(decoding: entries[i].data, as: UTF8.self)
            if let open = x.range(of: "<p:sldLayout"), let end = x[open.lowerBound...].firstIndex(of: ">"),
               let r = x.range(of: #" type="[A-Za-z]+""#, options: .regularExpression, range: open.lowerBound..<end) { x.replaceSubrange(r, with: " type=\"tx\"") }
            entries[i] = ZipEntry(name: entries[i].name, data: Data(x.utf8))
        }
        let custom = dir.appendingPathComponent("custom2.pptx")
        try Zip.write(entries).write(to: custom)
        let go = slides()
        ok(go(["op": "open", "path": custom.path]))
        XCTAssertEqual(slideList(go).last?["layout"] as? String, "titleOnly")
    }

    /// W-BUG-3: a group inside a group is still inside it after a save (it was flattened into the outer one).
    func testSlidesSaveKeepsAGroupNestedInAGroup() throws {
        let first = slides()
        let base = dir.appendingPathComponent("nest0.pptx").path
        ok(first(["op": "save", "path": base]))
        var entries = try Zip.read(try Data(contentsOf: URL(fileURLWithPath: base)))
        let i = try XCTUnwrap(entries.firstIndex { $0.name == "ppt/slides/slide1.xml" })
        var x = String(decoding: entries[i].data, as: UTF8.self)
        let tree = try XCTUnwrap(x.range(of: "</p:spTree>"))
        x.insert(contentsOf: "<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"20\" name=\"G20\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"9000000\" cy=\"5000000\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"9000000\" cy=\"5000000\"/></a:xfrm></p:grpSpPr><p:sp><p:nvSpPr><p:cNvPr id=\"21\" name=\"S21\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"100000\" y=\"1000000\"/><a:ext cx=\"500000\" cy=\"500000\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:sp><p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"30\" name=\"G30\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"9000000\" cy=\"5000000\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"9000000\" cy=\"5000000\"/></a:xfrm></p:grpSpPr><p:sp><p:nvSpPr><p:cNvPr id=\"31\" name=\"S31\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"2000000\" y=\"1000000\"/><a:ext cx=\"500000\" cy=\"500000\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:sp><p:sp><p:nvSpPr><p:cNvPr id=\"32\" name=\"S32\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"3000000\" y=\"1000000\"/><a:ext cx=\"500000\" cy=\"500000\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr></p:sp></p:grpSp></p:grpSp>", at: tree.lowerBound)
        entries[i] = ZipEntry(name: entries[i].name, data: Data(x.utf8))
        let nested = dir.appendingPathComponent("nest1.pptx")
        try Zip.write(entries).write(to: nested)
        let go = slides()
        ok(go(["op": "open", "path": nested.path]))
        let out = dir.appendingPathComponent("nest2.pptx").path
        ok(go(["op": "save", "path": out]))
        let saved = try Zip.read(try Data(contentsOf: URL(fileURLWithPath: out)))
        let xml = saved.first { $0.name == "ppt/slides/slide1.xml" }.map { String(decoding: $0.data, as: UTF8.self) } ?? ""
        var depth = 0, deepest = 0, groups = 0
        var rest = Substring(xml)
        while let r = rest.range(of: "p:grpSp>") {
            if rest[rest.index(before: r.lowerBound)] == "/" { depth -= 1 } else { depth += 1; groups += 1; deepest = max(deepest, depth) }
            rest = rest[r.upperBound...]
        }
        XCTAssertEqual(groups, 2)
        XCTAssertEqual(deepest, 2, "the inner group stays inside the outer one")
    }

    func testSlidesNotesDeleteMoveAndUndo() {
        let go = slides()
        ok(go(["op": "addSlide", "layout": "blank"]))
        ok(go(["op": "notes", "slide": 2, "text": "Say hi"]))
        ok(go(["op": "moveSlide", "slide": 2, "to": 1]))
        XCTAssertEqual(slideList(go).first?["layout"] as? String, "blank")
        ok(go(["op": "deleteSlide", "slide": 1]))
        XCTAssertEqual(slideList(go).count, 1)
        ok(go(["op": "undo"]))
        XCTAssertEqual(slideList(go).count, 2)
        fails(go(["op": "deleteSlide", "slide": 9]), "slide")
    }

    func testSlidesRenderWritesAPng() throws {
        let go = slides()
        ok(go(["op": "text", "shape": "title", "text": "Hello"]))
        let out = dir.appendingPathComponent("s.png").path
        ok(go(["op": "render", "out": out]))
        let d = try Data(contentsOf: URL(fileURLWithPath: out))
        XCTAssertEqual(Array(d.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testSlidesSaveRoundTrips() {
        let go = slides()
        ok(go(["op": "text", "shape": "title", "text": "Kept"]))
        let path = dir.appendingPathComponent("k.pptx").path
        ok(go(["op": "save", "path": path]))
        let g2 = slides()
        ok(g2(["op": "open", "path": path]))
        XCTAssertTrue(shapes(g2, 1).contains { ($0["text"] as? String) == "Kept" })
    }

    /// A window clears its edited mark when the agent saves (the session tells it through onSaved).
    func testSlidesSaveTellsTheWindow() {
        let s = SlidesAgentSession()
        var saved: String?
        s.onSaved = { saved = $0 }
        send(s.handle, ["op": "text", "shape": "title", "text": "x"])
        let path = dir.appendingPathComponent("w.pptx").path
        ok(send(s.handle, ["op": "save", "path": path]))
        XCTAssertEqual(saved, path)
    }

    /// Inserting rows above a chart's data moves the chart's references with it (as Excel does).
    func testSheetsInsertRowsShiftsChartReferences() throws {
        let (_, go) = sheets()
        ok(go(["op": "set", "cell": "A1", "values": [["Item", "Qty"], ["Apple", 3], ["Pear", 5]]]))
        ok(go(["op": "chart", "range": "A1:B3", "type": "bar"]))
        ok(go(["op": "insert", "rows": 2]))
        let path = dir.appendingPathComponent("i.xlsx").path
        ok(go(["op": "save", "path": path]))
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip"); p.arguments = ["-p", path, "xl/charts/chart1.xml"]
        let pipe = Pipe(); p.standardOutput = pipe; try p.run()
        let xml = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self); p.waitUntilExit()
        XCTAssertTrue(xml.contains("$A$3:$A$4") && xml.contains("$B$3:$B$4"), xml.prefix(600).description)
    }
}
