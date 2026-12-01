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
