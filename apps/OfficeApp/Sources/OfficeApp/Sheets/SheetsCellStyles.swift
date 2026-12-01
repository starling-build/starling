// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Home > Cell Styles: a gallery of the built-in named styles. Four tiles stand in the ribbon (the styles most reached
// for); the chevron opens the whole set, grouped, each drawn as a cell wearing it. Picking one gives the selection the
// style's font, fill, borders and number format, keeps its alignment and protection, and records the style's name so
// the file carries it as a real cell style (see `CellStyleCatalog`).
import Flutter
import FlutterSwiftBridge
import Foundation

extension WorkbookController {
    /// The built-in cell style the active cell wears (nil: Normal).
    var activeCellStyleName: String? { style(at: active).namedStyle }

    /// Gives the selection the named style; one undo step. "Normal" takes the style off.
    func applyCellStyle(_ name: String) {
        if let def = book.cellStyleDef(named: name) {
            setStyle { def.apply(to: &$0) }
            return
        }
        guard let entry = CellStyleCatalog.entry(named: name) else { return }
        setStyle { st in
            var n = entry.style
            // What a style leaves to the cell: how its text sits, whether it is locked, and the file format it came from.
            n.hAlign = st.hAlign
            n.centerAcross = st.centerAcross
            n.vAlign = st.vAlign; n.wrap = st.wrap; n.shrink = st.shrink; n.justify = st.justify
            n.readingOrder = st.readingOrder; n.indent = st.indent; n.rotation = st.rotation
            n.locked = st.locked; n.formulaHidden = st.formulaHidden
            n.baseXf = st.baseXf; n.pivotButton = st.pivotButton
            n.namedStyle = entry.id == 0 ? nil : entry.name
            st = n
        }
    }

    // MARK: The workbook's own styles

    /// Whether `name` can name a new style: not empty, not a built-in's, not another of the workbook's (case aside).
    func cellStyleNameProblem(_ name: String, besides existing: String? = nil) -> String? {
        let n = name.trimmingWhitespace()
        if n.isEmpty { return "Give the style a name" }
        if n.count > 255 { return "A style name has at most 255 characters" }
        let key = n.lowercased()
        if key != existing?.lowercased() {
            if CellStyleCatalog.all.contains(where: { $0.name.lowercased() == key }) || key == "normal" { return "\"\(n)\" is the name of a built-in style" }
            if book.cellStyleDefs.contains(where: { $0.name.lowercased() == key }) { return "There is already a style named \"\(n)\"" }
        }
        return nil
    }

    /// Makes a style of the active cell's formatting (the parts in `includes`), applies it to the selection, and lists
    /// it under Custom. One undo step. Returns false (nothing done) when the name will not do.
    @discardableResult
    func newCellStyle(named name: String, includes: Set<StyleAspect>) -> Bool {
        guard cellStyleNameProblem(name) == nil else { return false }
        let def = CellStyleDef(name: name.trimmingWhitespace(), from: style(at: active), includes: includes)
        structural {
            book.cellStyleDefs.append(def)
            // A format that has the style's look, so a file written now carries it even if no cell wears it.
            var probe = CellStyle(); def.apply(to: &probe)
            _ = book.styleIndex(probe)
            absorbingUndo { setStyle { def.apply(to: &$0) } }
        }
        return true
    }

    /// Changes the style: which parts it includes, and (`fromActiveCell`) its look, taken from the active cell. Every
    /// cell, row and column that wears it follows. One undo step.
    func modifyCellStyle(_ name: String, includes: Set<StyleAspect>, fromActiveCell: Bool) {
        guard let i = book.cellStyleDefs.firstIndex(where: { $0.name == name }) else { return }
        var def = book.cellStyleDefs[i]
        let cell = style(at: active)
        structural {
            if fromActiveCell { def = CellStyleDef(name: name, from: cell, includes: includes) } else { def.includes = includes }
            def.edited = true
            book.cellStyleDefs[i] = def
            var probe = CellStyle(); def.apply(to: &probe)
            _ = book.styleIndex(probe)
            _restyleEveryCell(wearing: name) { def.apply(to: &$0) }
        }
    }

    /// Takes the style away: the cells that wore it go back to Normal in the parts it included. One undo step.
    func deleteCellStyle(_ name: String) {
        guard let def = book.cellStyleDef(named: name) else { return }
        structural {
            book.cellStyleDefs.removeAll { $0.name == name }
            // Normal in the parts the style carried; the rest stays the cell's.
            let normal = CellStyleDef(name: name, from: CellStyle(), includes: def.includes)
            _restyleEveryCell(wearing: name) { st in
                normal.apply(to: &st)
                st.namedStyle = nil
            }
        }
    }

    /// Adds the styles of `other` (a workbook's custom styles) that this one does not have; those with a name already
    /// here are left alone. Returns how many came in.
    @discardableResult
    func mergeCellStyles(from other: [CellStyleDef]) -> Int {
        let new = other.filter { cellStyleNameProblem($0.name) == nil }
        guard !new.isEmpty else { return 0 }
        structural {
            for var d in new {
                d.edited = true
                book.cellStyleDefs.append(d)
                var probe = CellStyle(); d.apply(to: &probe)
                _ = book.styleIndex(probe)
            }
        }
        return new.count
    }

    /// `change` for every cell, whole row and whole column (on every sheet) whose format wears the style `name`.
    private func _restyleEveryCell(wearing name: String, _ change: (inout CellStyle) -> Void) {
        var memo: [Int: Int] = [:]
        func moved(_ index: Int) -> Int {
            if let m = memo[index] { return m }
            var st = book.style(index)
            guard st.namedStyle == name else { memo[index] = index; return index }
            change(&st)
            let n = book.styleIndex(st)
            memo[index] = n
            return n
        }
        for ws in book.sheets {
            for (a, c) in ws.cells where book.style(c.style).namedStyle == name {
                var cell = c
                cell.style = moved(c.style)
                ws.cells[a] = cell
            }
            for (row, attrs) in ws.rowAttrs { if let s = attrs["s"].flatMap({ Int($0) }) { let n = moved(s); if n != s { ws.rowAttrs[row]?["s"] = String(n) } } }
            ws.colAttrRuns = ws.colAttrRuns.map { run in
                guard let s = run.attrs["style"].flatMap({ Int($0) }) else { return run }
                var r = run; r.attrs["style"] = String(moved(s)); return r
            }
        }
    }
}

extension CellStyleCatalog.Entry {
    /// The style drawn as a cell wearing it: its text on its fill, in its font, with its lines.
    func swatch(_ fluent: FluentThemeData, width: Double, height: Double = 22, on: Bool = false) -> Widget {
        let s = style
        func line(_ side: String, _ drawn: Bool) -> BorderSide {
            guard drawn else { return BorderSide.none }
            let kind = s.borders.kinds[side] ?? "thin"
            let w: Double = kind == "thick" ? 3 : kind == "medium" ? 2 : kind == "double" ? 3 : 1
            return BorderSide(color: Color(Int64(0xFF000000) | Int64(s.borders.colors[side] ?? 0x000000)), width: w)
        }
        let b = s.borders
        let ink = Color(Int64(0xFF000000) | Int64(s.color ?? 0x000000))
        // A style without a fill shows on the chrome: its text in the ink the cell would have, white on the chrome's own.
        let background = s.fill.map { Color(Int64(0xFF000000) | Int64($0)) } ?? Color(0xFFFFFFFF)
        let shown = s.color == nil || s.color == 0xFFFFFF && s.fill == nil ? Color(0xFF000000) : ink
        let look = Flutter.TextStyle(color: shown, fontSize: min(13, (s.fontSize ?? 11) * 0.85 + 1),
                                     fontWeight: s.bold ? .bold : .normal, fontStyle: s.italic ? .italic : .normal,
                                     fontFamily: s.fontName.map(OfficeFonts.drawn))
        return DecoratedBox(
            decoration: BoxDecoration(color: background,
                                      border: Border(top: line("top", b.top), right: line("right", b.right),
                                                     bottom: line("bottom", b.bottom), left: line("left", b.left))),
            child: SizedBox(width: width, height: height,
                            child: Center(child: Text(name, style: look, softWrap: false))))
    }
}

extension WorkbookController {
    /// The Styles group's gallery: four tiles and the chevron with every style.
    func cellStylesGallery(_ fluent: FluentThemeData) -> Widget {
        let current = activeCellStyleName
        let tiles = ["Normal", "Good", "Bad", "Neutral"].compactMap { CellStyleCatalog.entry(named: $0) }.map { e -> Widget in
            let on = (current ?? "Normal") == e.name
            return FlatButton(child: e.swatch(fluent, width: 62), tip: e.name, name: e.name, checked: on, width: 70, height: 30,
                              action: { [weak self] in self?.applyCellStyle(e.name) })
        }
        // Good, Bad, Neutral and Normal stand in the menu; every other group is a submenu of its own (47 styles in one
        // list would run off a tablet's screen).
        func item(_ e: CellStyleCatalog.Entry) -> MenuFlyoutItem {
            MenuFlyoutItem(text: e.swatch(fluent, width: 140), onPressed: { [weak self] in self?.applyCellStyle(e.name) },
                           selected: (current ?? "Normal") == e.name)
        }
        func sub(_ title: String, _ entries: [CellStyleCatalog.Entry]) -> MenuFlyoutSubItem {
            MenuFlyoutSubItem(text: Text(title), items: entries.map(item))
        }
        var items: [MenuFlyoutItemBase] = CellStyleCatalog.entries(in: .goodBadNeutral).map(item)
        items.append(MenuFlyoutSeparator())
        items.append(sub(CellStyleCatalog.Group.dataAndModel.title, CellStyleCatalog.entries(in: .dataAndModel)))
        items.append(sub(CellStyleCatalog.Group.titles.title, CellStyleCatalog.entries(in: .titles)))
        let themed = CellStyleCatalog.entries(in: .themed)
        for prefix in ["20% - ", "40% - ", "60% - "] {
            items.append(sub("\(prefix)Accents", themed.filter { $0.name.hasPrefix(prefix) }))
        }
        items.append(sub("Accents", themed.filter { !$0.name.hasPrefix("20%") && !$0.name.hasPrefix("40%") && !$0.name.hasPrefix("60%") }))
        items.append(sub(CellStyleCatalog.Group.number.title, CellStyleCatalog.entries(in: .number)))
        // The workbook's own, then the commands that make and change them.
        if !book.cellStyleDefs.isEmpty {
            items.append(MenuFlyoutSeparator())
            items.append(MenuFlyoutItem(text: Text("Custom", style: fluent.typography.caption), onPressed: nil))
            items += book.cellStyleDefs.map { item($0.entry) }
        }
        items.append(MenuFlyoutSeparator())
        items.append(MenuFlyoutItem(text: Text("New Cell Style…"), onPressed: { [weak self] in self?.onCommand?(.cellStyleDialog(nil)) }))
        if let own = current, book.cellStyleDef(named: own) != nil {
            items.append(MenuFlyoutItem(text: Text("Modify “\(own)”…"), onPressed: { [weak self] in self?.onCommand?(.cellStyleDialog(own)) }))
            items.append(MenuFlyoutItem(text: Text("Delete “\(own)”"), onPressed: { [weak self] in self?.deleteCellStyle(own) }))
        }
        items.append(MenuFlyoutItem(text: Text("Merge Styles…"), onPressed: { [weak self] in self?.onCommand?(.mergeStyles) }))
        let box = DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: OfficeAppearance.border(fluent), width: 1),
                                      borderRadius: BorderRadius.all(Radius(circular: 4))),
            child: Padding(padding: EdgeInsets(left: 2, top: 2, right: 2, bottom: 2),
                           child: Row(mainAxisSize: .min, crossAxisAlignment: .center, children: tiles)))
        return Row(mainAxisSize: .min, crossAxisAlignment: .center, children: [
            box, Chrome.gap(2),
            FlatButton(child: Chrome.chevron(fluent), tip: "Cell Styles", name: "Cell Styles", width: 16, height: 34, menu: items),
        ])
    }
}
