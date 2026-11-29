// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-CE-2: Formulas > Insert Function (Shift+F3, the formula bar's fx). The first page is Excel's
// Insert Function dialog: search box with Go, the category list, the functions, and the picked one's
// syntax and description. OK turns it into Function Arguments: one box per argument with its value,
// the formula's result, and OK puts =NAME(arguments) in the active cell as one undo step.

import Flutter
import FlutterSwiftBridge
import Foundation

/// What the dialog shows, apart from the widgets (the tests drive this).
struct InsertFunctionModel {
    static let searchHint = "Type a brief description of what you want to do and then click Go"
    /// The drop-down's list: Excel's, with "Recommended" on top once a search has run.
    var categories: [String] { (searched == nil ? [] : ["Recommended"]) + ["Most Recently Used", "All"] + FunctionCatalog.categories }

    var category = "Most Recently Used"
    var searched: [FunctionCatalog.Entry]? = nil
    var selected: String? = nil
    var recent: [String] = FunctionCatalog.defaultRecent

    var list: [FunctionCatalog.Entry] {
        if category == "Recommended" { return searched ?? [] }
        return FunctionCatalog.functions(in: category, recent: recent)
    }

    init(recent: [String] = FunctionCatalog.recent) {
        self.recent = recent
        selected = list.first?.name
    }

    mutating func pick(category c: String) {
        category = c
        selected = list.first?.name
    }

    /// Go: the matches go under "Recommended", the first one picked. No match leaves the list as it was.
    mutating func search(_ text: String) {
        let hits = FunctionCatalog.search(text == Self.searchHint ? "" : text)
        guard !hits.isEmpty else { return }
        searched = hits
        category = "Recommended"
        selected = hits.first?.name
    }

    var entry: FunctionCatalog.Entry? { selected.flatMap { FunctionCatalog.byName[$0] } }
}

/// Function Arguments: the boxes and the formula they make.
struct FunctionArgumentsModel {
    let entry: FunctionCatalog.Entry
    var values: [String]

    init(_ e: FunctionCatalog.Entry, values: [String] = []) {
        entry = e
        self.values = values
        while self.values.count < named.count { self.values.append("") }
    }

    /// The argument names without the "..." marker or the optional brackets.
    var named: [String] {
        entry.args.filter { $0 != "..." }.map { $0.hasPrefix("[") ? String($0.dropFirst().dropLast()) : $0 }
    }
    var repeats: Bool { entry.args.last == "..." }

    /// Each box's label: the named ones, then for a list (number1, number2, ...) the next numbers.
    var labels: [String] {
        var out = named
        guard repeats, let last = named.last else { return out }
        let stem = String(last.reversed().drop { $0.isNumber }.reversed())
        let n = Int(last.dropFirst(stem.count)) ?? out.count
        var i = n + 1
        while out.count < values.count { out.append(stem + String(i)); i += 1 }
        return out
    }

    /// Whether `label` is required (bold in Excel).
    func required(_ i: Int) -> Bool {
        let args = entry.args.filter { $0 != "..." }
        return i < args.count && !args[i].hasPrefix("[")
    }

    /// Typing in the last box of a list opens the next one, as Excel's does (up to 255).
    mutating func set(_ i: Int, _ text: String) {
        guard i < values.count else { return }
        values[i] = text
        if repeats, i == values.count - 1, !text.trimmingWhitespace().isEmpty, values.count < 255 { values.append("") }
    }

    /// "=NAME(a,b)": the boxes up to the last filled one; an empty box between two filled ones stays empty.
    var formula: String {
        let parts = values.map { $0.trimmingWhitespace() }
        let used = (parts.lastIndex { !$0.isEmpty }).map { Array(parts[...$0]) } ?? []
        return "=" + entry.name + "(" + used.joined(separator: ",") + ")"
    }
}

extension FunctionCatalog {
    /// The Most Recently Used list this session (OK in Function Arguments puts the function first).
    nonisolated(unsafe) static var recent = defaultRecent

    static func used(_ name: String) {
        recent.removeAll { $0 == name }
        recent.insert(name, at: 0)
        if recent.count > 10 { recent.removeLast(recent.count - 10) }
    }
}

extension WorkbookController {
    /// Function Arguments' OK: the formula goes into the active cell.
    func insertFunction(_ args: FunctionArgumentsModel) {
        setInput(args.formula, at: active)
        FunctionCatalog.used(args.entry.name)
    }

    /// What a box or the whole formula comes to, as the dialog shows it after "=".
    func functionPreview(_ text: String) -> String {
        let t = text.trimmingWhitespace()
        guard !t.isEmpty else { return "" }
        let v = engine.evaluate(t.hasPrefix("=") ? t : "=" + t, sheet: activeSheet, at: active)
        if case .text(let s) = v { return "\"" + s + "\"" }
        return NumberFormat.display(v, "General").text
    }
}

final class InsertFunctionDialog: StatefulWidget {
    let controller: WorkbookController
    let onClose: () -> Void
    init(controller: WorkbookController, onClose: @escaping () -> Void) {
        self.controller = controller
        self.onClose = onClose
        super.init()
    }
    override func createState() -> State<StatefulWidget> { InsertFunctionDialogState() }
}

final class InsertFunctionDialogState: State<StatefulWidget> {
    private var _w: InsertFunctionDialog { widget as! InsertFunctionDialog }
    private(set) var model = InsertFunctionModel()
    /// Set once OK leaves the first page: the dialog is Function Arguments from then on.
    private(set) var arguments: FunctionArgumentsModel? = nil
    let query = TextEditingController()
    private var _boxes: [TextEditingController] = []

    func go() { setState { model.search(query.text) } }
    func pick(category c: String) { setState { model.pick(category: c) } }
    func pick(function name: String) { setState { model.selected = name } }

    /// OK on the first page opens Function Arguments; on the second it writes the formula.
    func ok() {
        if let a = arguments {
            _w.controller.insertFunction(a)
            _w.onClose()
            return
        }
        guard let e = model.entry else { return }
        setState {
            arguments = FunctionArgumentsModel(e)
            _boxes = arguments!.values.map { _ in TextEditingController() }
        }
    }

    func type(_ i: Int, _ text: String) {
        guard var a = arguments else { return }
        a.set(i, text)
        setState {
            arguments = a
            while _boxes.count < a.values.count { _boxes.append(TextEditingController()) }
        }
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        if let a = arguments { return _argumentsPage(a, fluent) }
        let gap: (Double) -> Widget = { SizedBox(width: nil, height: $0, child: nil) }
        let list = model.list
        let rows: [Widget] = list.map { e in
            SizedBox(key: ValueKey("if-fn-\(e.name)"), width: nil, height: Chrome.tap(24), child: FlatButton(
                child: Padding(padding: EdgeInsets(left: 6, top: 0, right: 6, bottom: 0), child: Text(e.name)),
                checked: model.selected == e.name, width: nil, height: Chrome.tap(24), alignLeft: true,
                action: { [weak self] in self?.pick(function: e.name) }))
        }
        let e = model.entry
        let page = Column(mainAxisSize: .min, crossAxisAlignment: .stretch, children: [
            Text("Search for a function:"), gap(4),
            Row(children: [
                Expanded(child: SizedBox(width: nil, height: Chrome.touchFieldHeight, child: FluentTextBox(
                    key: ValueKey("if-search"), controller: query, placeholderText: InsertFunctionModel.searchHint,
                    onSubmitted: { [weak self] _ in self?.go() }))),
                SizedBox(width: 8, height: nil, child: nil),
                SizedBox(key: ValueKey("if-go"), width: 64, height: Chrome.touchFieldHeight,
                         child: FlatButton(child: Text("Go"), checked: false, width: 64, height: Chrome.touchFieldHeight ?? 28, action: { [weak self] in self?.go() })),
            ]),
            gap(8),
            Row(children: [
                SizedBox(width: 130, height: nil, child: Text("Or select a category:")),
                SizedBox(width: 220, height: nil, child: ComboBox<String>(
                    key: ValueKey("if-category"), value: model.category,
                    items: model.categories.map { ComboBoxItem<String>(value: $0, child: Text($0)) },
                    onChanged: { [weak self] v in if let v { self?.pick(category: v) } })),
            ]),
            gap(8),
            Text("Select a function:"), gap(4),
            SizedBox(width: nil, height: 168, child: SingleChildScrollView(child: Column(crossAxisAlignment: .stretch, children: rows))),
            gap(8),
            Text(e?.syntax ?? "", style: fluent.typography.bodyStrong),
            gap(2),
            Text(e?.summary ?? "", style: fluent.typography.caption),
        ])
        return DialogShell(title: "Insert Function", page: page, okLabel: "OK", cancelLabel: "Cancel",
                           okEnabled: e != nil, width: 560,
                           onOK: { [weak self] in self?.ok() }, onCancel: _w.onClose)
    }

    private func _argumentsPage(_ a: FunctionArgumentsModel, _ fluent: FluentThemeData) -> Widget {
        let gap: (Double) -> Widget = { SizedBox(width: nil, height: $0, child: nil) }
        let c = _w.controller
        var rows: [Widget] = [Text(a.entry.name, style: fluent.typography.bodyStrong), gap(6)]
        for (i, label) in a.labels.enumerated() where i < _boxes.count {
            let shown = c.functionPreview(a.values[i])
            rows.append(Row(children: [
                SizedBox(width: 120, height: nil, child: Text(label, style: a.required(i) ? fluent.typography.bodyStrong : fluent.typography.body)),
                SizedBox(width: 180, height: Chrome.touchFieldHeight, child: FluentTextBox(
                    key: ValueKey("fa-arg-\(i)"), controller: _boxes[i], placeholderText: "",
                    onChanged: { [weak self] t in self?.type(i, t) })),
                SizedBox(width: 8, height: nil, child: nil),
                Expanded(child: Text(shown.isEmpty ? "" : "= " + shown, style: fluent.typography.caption)),
            ]))
            rows.append(gap(4))
        }
        let result = a.values.contains { !$0.trimmingWhitespace().isEmpty } ? c.functionPreview(a.formula) : ""
        rows += [
            gap(4), Text(a.entry.summary, style: fluent.typography.caption), gap(8),
            Text("Formula result = " + result, key: ValueKey("fa-result")),
        ]
        return DialogShell(title: "Function Arguments", page: Column(mainAxisSize: .min, crossAxisAlignment: .stretch, children: rows),
                           okLabel: "OK", cancelLabel: "Cancel", width: 480,
                           onOK: { [weak self] in self?.ok() }, onCancel: _w.onClose)
    }
}
