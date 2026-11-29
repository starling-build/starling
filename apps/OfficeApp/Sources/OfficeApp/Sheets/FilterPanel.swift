// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// A filter dropdown's panel, as Excel's: sort the table by this column,
// clear this column's filter, search the values, tick the ones to show,
// OK. The value rows are a lazy list, which does not rebuild its rows when
// the panel does — so each row listens to the ticks itself.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

/// The ticked values, shared by every row of the list.
final class _FilterTicks: ChangeNotifier {
    var checked: Set<String>
    init(_ checked: Set<String>) { self.checked = checked }
    func set(_ value: String, _ on: Bool) {
        if on { checked.insert(value) } else { checked.remove(value) }
        notifyListeners()
    }
    func setAll(_ values: [String], _ on: Bool) {
        if on { checked.formUnion(values) } else { checked.subtract(values) }
        notifyListeners()
    }
}

final class FilterPanel: StatefulWidget {
    let controller: WorkbookController
    let col: Int
    /// A table's arrow (the table's index on the sheet): its own filter, not the sheet's.
    let table: Int?
    let onClose: () -> Void

    init(controller: WorkbookController, col: Int, table: Int? = nil, onClose: @escaping () -> Void) {
        self.controller = controller
        self.col = col
        self.table = table
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { FilterPanelState() }
}

final class FilterPanelState: State<StatefulWidget> {
    private var _w: FilterPanel { widget as! FilterPanel }
    private var _values: [String] = []
    private var _ticks = _FilterTicks([])
    private let _search = TextEditingController()
    private var _query = ""

    override func initState() {
        super.initState()
        let c = _w.controller
        let allowed: Set<String>?
        if let (ti, pos) = _table {
            _values = c.tableFilterValues(ti, pos: pos)
            allowed = c.sheet.tables[ti].filters[pos]
        } else {
            _values = c.filterValues(col: _w.col)
            allowed = c.sheet.autoFilter?.columns[_w.col]
        }
        _ticks = _FilterTicks(allowed.map { Set(_values).intersection($0) } ?? Set(_values))
    }

    /// The table and the column's place in it, for a table's arrow.
    private var _table: (Int, Int)? {
        guard let ti = _w.table, _w.controller.sheet.tables.indices.contains(ti) else { return nil }
        return (ti, _w.col - _w.controller.sheet.tables[ti].ref.left)
    }

    override func dispose() {
        _search.dispose()
        _ticks.dispose()
        super.dispose()
    }

    private var _shown: [String] {
        _query.isEmpty ? _values : _values.filter { $0.lowercased().containsSubstring(_query.lowercased()) }
    }

    private func _apply() {
        let c = _w.controller
        let shown = _shown
        // With a search, only what matches it and is ticked shows (Excel's
        // default "Select All Search Results").
        var allowed = _query.isEmpty ? _ticks.checked : _ticks.checked.intersection(shown)
        allowed = allowed.intersection(_values)
        let picks = allowed.count == _values.count ? nil : allowed
        if let (ti, pos) = _table { c.setTableFilter(ti, pos: pos, allowed: picks) } else { c.setFilter(col: _w.col, allowed: picks) }
        _w.onClose()
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let c = _w.controller
        let col = _w.col
        let table = _table
        let filtered = table.map { c.sheet.tables[$0.0].filters[$0.1] != nil || c.sheet.tables[$0.0].rules[$0.1] != nil }
            ?? (c.sheet.autoFilter?.columns[col] != nil || c.sheet.autoFilter?.rules[col] != nil)
        let ti = table?.0
        // (A table filter of a kind not modelled here is kept as written, not changed.)
        let modelled = table.map { c.sheet.tables[$0.0].filtersModelled } ?? true
        let fills = Array(c.filterColors(col: col, fill: true, table: ti).prefix(4))
        let header = CellAddress.columnName(col)
        let top = table.map { c.sheet.tables[$0.0].ref.top } ?? c.sheet.autoFilter?.range.top ?? 0
        let title = c.filterText(CellAddress(row: top, col: col))
        let name = title.isEmpty ? "Column \(header)" : "“\(title)”"
        let close = _w.onClose
        func action(_ icon: IconData, _ label: String, enabled: Bool = true, _ run: @escaping () -> Void) -> Widget {
            FlyoutListTile(onPressed: enabled ? { run(); close() } : nil,
                           icon: Icon(icon, size: 16, color: fluent.resources.textFillColorPrimary),
                           text: Text(label), margin: EdgeInsets(left: 0, top: 0, right: 0, bottom: 1))
        }
        let shown = _shown
        let ticks = _ticks
        let all = AnimatedBuilder(animation: ticks, builder: { _, _ in
            let on = shown.allSatisfy { ticks.checked.contains($0) }
            let some = shown.contains { ticks.checked.contains($0) }
            return Checkbox(checked: on ? true : some ? nil : false,
                            onChanged: { _ in ticks.setAll(shown, !on) },
                            content: Text(self._query.isEmpty ? "(Select All)" : "(Select All Search Results)"))
        })
        let list = ListView(key: ValueKey("filter-\(col)-\(_query)"), itemCount: shown.count) { _, i in
            guard i < shown.count else { return SizedBox(width: 0, height: 0, child: nil) }
            let v = shown[i]
            return AnimatedBuilder(animation: ticks, builder: { _, _ in
                Padding(padding: EdgeInsets(left: 0, top: 3, right: 0, bottom: 3), child: Checkbox(
                    checked: ticks.checked.contains(v),
                    onChanged: { on in ticks.set(v, on ?? false) },
                    content: Text(v.isEmpty ? "(Blanks)" : v, maxLines: 1)))
            })
        }
        var sorts: [Widget] = [
            action(FluentSystemIcons.sort, "Sort A to Z") { c.sortFilter(col: col, ascending: true, table: ti) },
            action(FluentSystemIcons.sort, "Sort Z to A") { c.sortFilter(col: col, ascending: false, table: ti) },
        ]
        for rgb in fills {
            // Sort by Colour: one line per fill in the column, putting its cells first.
            let swatch = SizedBox(width: 16, height: 16, child: ColoredBox(color: Color(Int64(0xFF00_0000 | (rgb & 0xFFFFFF)))))
            sorts.append(FlyoutListTile(onPressed: { c.sortFilterByColor(col: col, fill: true, rgb: rgb, table: ti); close() },
                                        icon: swatch, text: Text("Sort by Colour"), margin: EdgeInsets(left: 0, top: 0, right: 0, bottom: 1)))
        }
        return FlyoutContent(
            child: SizedBox(width: 260, height: nil, child: Column(mainAxisSize: .min, crossAxisAlignment: .stretch, children: sorts + [
                Padding(padding: EdgeInsets(left: 0, top: 4, right: 0, bottom: 4),
                        child: SizedBox(width: nil, height: 1, child: ColoredBox(color: fluent.resources.dividerStrokeColorDefault))),
                action(FluentSystemIcons.close, "Clear Filter From \(name)", enabled: filtered) {
                    if let (ti, pos) = table { c.setTableFilter(ti, pos: pos, allowed: nil) } else { c.setFilter(col: col, allowed: nil) }
                },
                action(FluentSystemIcons.grid, "Number Filters…", enabled: modelled) { c.onCommand?(.columnFilter(col: col, kind: "Number", table: ti)) },
                action(FluentSystemIcons.grid, "Text Filters…", enabled: modelled) { c.onCommand?(.columnFilter(col: col, kind: "Text", table: ti)) },
                action(FluentSystemIcons.grid, "Date Filters…", enabled: modelled) { c.onCommand?(.columnFilter(col: col, kind: "Date", table: ti)) },
                action(FluentSystemIcons.paintBrush, "Filter by Colour…", enabled: modelled) { c.onCommand?(.columnFilter(col: col, kind: "Colour", table: ti)) },
                Chrome.gap(6),
                SizedBox(width: nil, height: Chrome.fieldHeight, child: FluentTextBox(
                    controller: _search, placeholderText: "Search",
                    onChanged: { [weak self] q in self?.setState { self?._query = q } },
                    // (The box takes the keyboard as the panel opens: a
                    // word typed to search went into the header cell,
                    // over its name — seen on screen 2026-10-13.)
                    onSubmitted: { [weak self] _ in self?._apply() }, autofocus: true)),
                Chrome.gap(6),
                all,
                SizedBox(width: nil, height: min(220, Double(max(1, shown.count)) * 28), child: list),
                Chrome.gap(8),
                Row(mainAxisAlignment: .end, children: [
                    FilledButton(onPressed: { [weak self] in self?._apply() }, child: Text("OK")),
                    Chrome.gap(6),
                    Button(onPressed: close, child: Text("Cancel")),
                ]),
            ])))
    }
}
