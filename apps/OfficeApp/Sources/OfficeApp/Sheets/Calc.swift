// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Formula evaluation: references resolve against the workbook, values
// coerce the way Excel coerces them, and a recalculation evaluates every
// formula once, on demand and memoised, so the order follows the
// dependencies by itself. A formula met again while it is being computed
// is a circular reference: Excel warns and shows 0, and so does this.
//
// Recalculation is whole-workbook for now (one pass over every formula,
// each evaluated once): fast enough well past the sheets people type by
// hand. A dependency graph that recomputes only what a change reaches is
// the plan's next step when a real file says it is needed.

import Foundation

/// What an expression evaluates to before it lands in a cell: a value, a
/// reference to cells (a function like SUM wants the cells, not one
/// value), or an array (a function's computed list).
enum EvalValue {
    case scalar(CellValue)
    case range(sheet: Int, CellRange)
    case array([[CellValue]])

    static func number(_ n: Double) -> EvalValue {
        n.isNaN || n.isInfinite ? .scalar(.error(.num)) : .scalar(.number(n))
    }
    static func error(_ e: ExcelError) -> EvalValue { .scalar(.error(e)) }
}

/// Where a formula is being evaluated: its sheet and cell.
struct EvalContext {
    let engine: CalcEngine
    let sheet: Int
    let cell: CellAddress
    /// A dynamic-array formula: operators work element by element.
    var dynamic = false
    /// LET's names and a LAMBDA's parameters in scope, upper-cased.
    var locals: [String: EvalValue] = [:]
    /// How many LAMBDA calls deep this is; a runaway recursion stops at
    /// Excel's own limit rather than the stack's.
    var lambdaDepth = 0
}

final class CalcEngine {
    let book: Workbook
    /// Formula cells of this pass: being computed, or done.
    private var _visiting: [SheetCell] = []
    private var _visitingSet: Set<SheetCell> = []
    private var _done: Set<SheetCell> = []
    /// Cells found in a cycle during the last recalculation.
    private(set) var circular: Set<SheetCell> = []
    /// The formulas on a loop, as the last ordering walk found them.
    private var _cycle: Set<SheetCell> = []
    /// NOW()/TODAY() during one pass, so a sheet agrees with itself.
    private(set) var now: Double = ExcelDate.now()

    struct SheetCell: Hashable {
        let sheet: Int
        let cell: CellAddress
    }

    /// Read the values the cells already hold instead of computing them
    /// (a saver's or a reader's engine over a book a recalculation has
    /// filled in): never recurses.
    var storedValuesOnly = false

    /// SHEETS_CALC_TRACE=1: each full pass's ordering and evaluation times on stderr.
    private static let _trace = ProcessInfo.processInfo.environment["SHEETS_CALC_TRACE"] != nil

    init(_ book: Workbook) { self.book = book }

    /// Recompute every formula in the workbook, inputs before the
    /// formulas that read them.
    func recalculate() {
        _graph = nil
        _orderMemo = nil
        _rangeCache.removeAll(keepingCapacity: true); _textIndexCache.removeAll(keepingCapacity: true)
        _extents.removeAll()
        _done.removeAll(keepingCapacity: true)
        _visiting.removeAll()
        _visitingSet.removeAll()
        circular.removeAll()
        now = ExcelDate.now()
        // Evaluation recurses into the cells a formula reads; in sheet order
        // a long chain (a running total down 100,000 rows) would recurse once
        // per row and overflow the stack. So the order comes first, from an
        // iterative walk over each formula's references, and each value is
        // then computed with its inputs already done.
        // Spills from the last pass order this one (a cell reading a spilled
        // value comes after the formula that spills it); a pass that finds new
        // ones runs again with them known, until nothing moves.
        // Spills are recomputed from nothing: rows moved or formulas changed
        // since, so the old ones are only a guide to the order.
        // (Not from the last pass's: a spill that pass made can close a
        // loop this one's would not, and the cells on it come out 0 — a
        // full pass then gave one answer from one state and another from
        // the next (SheetsEngineTests' random edits, seed 182). From none,
        // the rounds below find them again from the inputs alone.)
        _knownSpills = [:]
        for ws in book.sheets {
            ws.spilled.removeAll()
            for (a, c) in ws.cells where c.spillRange != nil { ws.cells[a]?.spillRange = nil }
        }
        for round in 0 ..< 4 {
            if round > 0 {
                _knownSpills = _collectSpills()
                _graph = nil
                _done.removeAll(keepingCapacity: true)
                _rangeCache.removeAll(keepingCapacity: true); _textIndexCache.removeAll(keepingCapacity: true)
                _extents.removeAll()
                circular.removeAll()
            }
            spillsChanged = false
            _reentered.removeAll()
            // What the pass starts from (spill ranges and the values they hold): when it ends in the same state,
            // the next round would start from the same state and compute the same cells again.
            let startSpills = round > 0 ? book.sheets.map { $0.spilled } : []
            let startKnown = round > 0 ? _spillSignature(_knownSpills) : []
            _pass()
            if !spillsChanged || round == 3 { break }
            if round > 0, _spillSignature(_collectSpills()) == startKnown,
               zip(book.sheets, startSpills).allSatisfy({ $0.spilled == $1 }) { break }
        }
        if book.iterate, !_reentered.isEmpty { _iterate() }
    }

    /// Cells that read themselves through a loop in this pass, when the
    /// workbook iterates instead of flagging the loop.
    private var _reentered: Set<SheetCell> = []

    /// Repeat the pass until no looped cell moves by more than the
    /// workbook's delta, or its count of iterations is spent.
    private func _iterate() {
        let loop = _reentered
        for _ in 1 ..< max(1, book.iterateCount) {
            let before = loop.map { book.sheets[$0.sheet].cells[$0.cell]?.value ?? .empty }
            _done.removeAll(keepingCapacity: true)
            _rangeCache.removeAll(keepingCapacity: true); _textIndexCache.removeAll(keepingCapacity: true)
            _pass()
            var moved = 0.0
            for (k, old) in zip(loop, before) {
                let new = book.sheets[k.sheet].cells[k.cell]?.value ?? .empty
                if case .number(let x) = old, case .number(let y) = new { moved = max(moved, abs(x - y)) }
                else if old != new { moved = .infinity }
            }
            if moved <= book.iterateDelta { break }
        }
    }

    private func _pass() {
        let t0 = Date()
        let order = _evaluationOrder()
        #if !os(WASI)
        if Self._trace { FileHandle.standardError.write(Data("[calc] order \(order.count) in \(Date().timeIntervalSince(t0))s\n".utf8)) }
        #endif
        let t1 = Date()
        for key in order { _ = value(key.sheet, key.cell) }
        #if !os(WASI)
        if Self._trace { FileHandle.standardError.write(Data("[calc] values in \(Date().timeIntervalSince(t1))s\n".utf8)) }
        #endif
    }

    /// A node of the walk: a formula cell, or a range whose formula cells
    /// are its inputs (shared by every formula reading that range).
    private enum _Node: Hashable {
        case cell(SheetCell)
        case range(Int, CellRange)
    }

    /// The dependency graph of the last full pass, kept while formulas stay
    /// as they are, so an edit to values recomputes only what reads them.
    private struct _Graph {
        var order: [SheetCell]
        var formulaCells: Set<SheetCell>
        /// Who reads a single cell, by that cell; who reads a range, by the
        /// range's columns (wide ranges apart, checked always).
        var cellReaders: [SheetCell: [SheetCell]] = [:]
        var ranges: [(sheet: Int, range: CellRange, readers: [SheetCell])] = []
        var byColumn: [Int: [Int: [Int]]] = [:]      // sheet → column → indexes into ranges
        var wide: [Int] = []
        /// Formulas whose inputs cannot be known ahead (NOW, OFFSET, a
        /// table reference): always recomputed.
        var volatile: Set<SheetCell> = []
    }
    private var _graph: _Graph? = nil

    /// A range's values, row by row, gathered once per pass: every formula
    /// in a range is computed before anything that reads the range (the
    /// order says so), so all its readers can share one copy.
    private struct _RangeKey: Hashable { let sheet: Int; let range: CellRange }
    private var _rangeCache: [_RangeKey: [CellValue]] = [:]
    /// Per range: its text cells by case-folded text -> their positions in rangeValues' order (ascending). Lets SUMIFS/COUNTIFS
    /// with an exact text criterion visit only the matching cells instead of scanning the whole column for every formula.
    /// Dropped with _rangeCache; not kept while a cycle is being walked.
    private var _textIndexCache: [_RangeKey: [String: [Int]]] = [:]
    /// The key two cells share exactly when compare() calls them equal: text folded to lower case; a number to 15 significant digits.
    static func indexKey(_ v: CellValue) -> String? {
        switch v {
        case .text(let s): return s.isEmpty ? nil : "t" + s.lowercased()
        case .number(let x):
            guard x.isFinite else { return nil }
            if x == 0 { return "n0" }
            let e = Double(Int(floor(log10(abs(x)))))
            return "n" + String(Int64((x * pow(10.0, 14 - e)).rounded()), radix: 10) + "e" + String(Int(e))
        default: return nil
        }
    }
    /// Positions (ascending) of every cell in the range that could equal `v` under compare(): a superset (a number's own 15-digit
    /// bucket and the two beside it, since compare's tolerance does not follow the bucket edges); callers check each with compare().
    func candidates(_ sheet: Int, _ r: CellRange, _ v: CellValue) -> [Int] {
        guard let k = CalcEngine.indexKey(v) else { return [] }
        let idx = textIndex(sheet, r)
        guard case .number(let x) = v, x != 0 else { return idx[k] ?? [] }
        let e = Double(Int(floor(log10(abs(x))))), m = Int64((x * pow(10.0, 14 - e)).rounded())
        var out: [Int] = []
        for d in [Int64(-1), 0, 1] { if let l = idx["n" + String(m + d) + "e" + String(Int(e))] { out.append(contentsOf: l) } }
        return out.sorted()
    }
    func textIndex(_ sheet: Int, _ r: CellRange) -> [String: [Int]] {
        let key = _RangeKey(sheet: sheet, range: r)
        if let v = _textIndexCache[key] { return v }
        var out: [String: [Int]] = [:]
        for (i, v) in rangeValues(sheet, r).enumerated() { if let k = CalcEngine.indexKey(v) { out[k, default: []].append(i) } }
        if _visiting.count <= 1 { _textIndexCache[key] = out }
        return out
    }

    /// A sheet's used extent, for one pass (and after it while no cell is
    /// added or removed): writing computed values back would otherwise make
    /// every reader of a whole column rescan the sheet. Each pass starts
    /// afresh, since moving rows keeps the count and changes the extent.
    private var _extents: [Int: (count: Int, spilled: Int, extent: CellAddress)] = [:]

    /// (Spilled cells are on the sheet too: a range ending past the last cell of its own still reads them.)
    func usedExtent(_ sheet: Int) -> CellAddress {
        let ws = book.sheets[sheet]
        if let e = _extents[sheet], e.count == ws.cells.count, e.spilled == ws.spilled.count { return e.extent }
        var e = ws.usedExtent
        for a in ws.spilled.keys { e.row = max(e.row, a.row); e.col = max(e.col, a.col) }
        _extents[sheet] = (ws.cells.count, ws.spilled.count, e)
        return e
    }

    /// One cell as a range read sees it: a formula is calculated first; a spill's cell holds the spilled value.
    func cellValue(_ sheet: Int, _ a: CellAddress) -> CellValue {
        let ws = book.sheets[sheet]
        if let cell = ws.cells[a] {
            if cell.formula != nil { return value(sheet, a) }
            // (An empty styled cell under a spill holds no value of its own: the spilled one shows.)
            if cell.value == .empty, let sp = ws.spilled[a] { return sp }
            return cell.value
        }
        return ws.spilled[a] ?? .empty
    }

    func rangeValues(_ sheet: Int, _ r: CellRange) -> [CellValue] {
        let key = _RangeKey(sheet: sheet, range: r)
        if let v = _rangeCache[key] { return v }
        let ws = book.sheets[sheet]
        var out: [CellValue] = []
        out.reserveCapacity(r.area)
        for row in r.top ... r.bottom {
            for col in r.left ... r.right {
                let a = CellAddress(row: row, col: col)
                // (A cell another formula spills into holds that value:
                // SUM(A1:C11) over SEQUENCE(2)'s second cell left it out.)
                out.append(cellValue(sheet, a))
            }
        }
        // Not kept while a cycle is being walked: its cells are not final.
        if _visiting.count <= 1 { _rangeCache[key] = out }
        return out
    }

    /// Recompute after `changed` cells (on `sheet`) took new values: only
    /// the formulas that read them, directly or not, and the volatile ones —
    /// or everything, when formulas themselves changed.
    func recalculate(changed: [CellAddress], sheet: Int, formulasChanged: Bool) {
        guard !formulasChanged, let g = _graph, circular.isEmpty, _reentered.isEmpty else { recalculate(); return }
        // Typing into a spill's cells, or anything while a formula is blocked
        // (#SPILL!), changes what spills where: a full pass sorts it out.
        let ws0 = book.sheets[sheet]
        if changed.contains(where: { ws0.spilled[$0] != nil })
            || book.sheets.contains(where: { $0.cells.values.contains { $0.formula != nil && $0.value == .error(.spill) } }) {
            recalculate(); return
        }
        now = ExcelDate.now()
        _rangeCache.removeAll(keepingCapacity: true); _textIndexCache.removeAll(keepingCapacity: true)
        _extents.removeAll()
        var dirty = Set<SheetCell>()
        var queue = changed.map { SheetCell(sheet: sheet, cell: $0) } + Array(g.volatile)
        for v in g.volatile { dirty.insert(v) }
        // (A formula typed again as it was is new to its cell, which holds
        // no value yet: it computes too, not only what reads it — retyping
        // a blocked FILTER left it empty, where it is #SPILL!.)
        for a in changed where g.formulaCells.contains(SheetCell(sheet: sheet, cell: a)) { dirty.insert(SheetCell(sheet: sheet, cell: a)) }
        while let x = queue.popLast() {
            // A spill's other cells take new values with its anchor, and cells read them as their own.
            if let sr = book.sheets[x.sheet].cells[x.cell]?.spillRange, !sr.isSingle, g.formulaCells.contains(x) {
                for row in sr.top ... sr.bottom {
                    for col in sr.left ... sr.right where !(row == x.cell.row && col == x.cell.col) {
                        queue.append(SheetCell(sheet: x.sheet, cell: CellAddress(row: row, col: col)))
                    }
                }
            }
            var readers = g.cellReaders[x] ?? []
            var candidates = g.wide
            if let cols = g.byColumn[x.sheet], let list = cols[x.cell.col] { candidates += list }
            for i in candidates where g.ranges[i].sheet == x.sheet && g.ranges[i].range.contains(x.cell) {
                readers += g.ranges[i].readers
            }
            for r in readers where dirty.insert(r).inserted { queue.append(r) }
        }
        _visiting.removeAll()
        _visitingSet.removeAll()
        _done = g.formulaCells.subtracting(dirty)
        spillsChanged = false
        // A spill that grew, shrank or appeared may change what other cells
        // read: then everything, in an order that knows it.
        let before = g.formulaCells.filter { dirty.contains($0) }.map { ($0, book.sheets[$0.sheet].cells[$0.cell]?.spillRange) }
        for key in g.order where dirty.contains(key) { _ = value(key.sheet, key.cell) }
        if spillsChanged, before.contains(where: { book.sheets[$0.0.sheet].cells[$0.0.cell]?.spillRange != $0.1 }) {
            recalculate()
        }
    }

    /// The order last built in this recalculate(), and what it was built from: the formulas cannot change inside one, so
    /// a round whose known spills are the last round's (and each iteration of a looping book) walks the same graph.
    private var _orderMemo: (spills: [Int], order: [SheetCell], graph: _Graph, cycle: Set<SheetCell>)? = nil

    private func _evaluationOrder() -> [SheetCell] {
        var sig: [Int] = []
        for (si, l) in _knownSpills.sorted(by: { $0.key < $1.key }) {
            for (a, r) in l.sorted(by: { ($0.0.row, $0.0.col) < ($1.0.row, $1.0.col) }) { sig += [si, a.row, a.col, r.top, r.left, r.bottom, r.right] }
        }
        if let m = _orderMemo, m.spills == sig {
            _cycle = m.cycle; _graph = m.graph
            return m.order
        }
        let order = _buildEvaluationOrder()
        if let g = _graph { _orderMemo = (sig, order, g, _cycle) }
        return order
    }

    private func _buildEvaluationOrder() -> [SheetCell] {
        // Every formula cell, sorted; its position is its id in the walk below. (The walk keeps its marks in arrays
        // indexed by id, not in dictionaries keyed by node: a dictionary hit per mark per edge was a fifth of a big book's load.)
        var found: [(SheetCell, FormulaExpr)] = []
        for (si, sheet) in book.sheets.enumerated() {
            for (addr, cell) in sheet.cells { if let f = cell.formula { found.append((SheetCell(sheet: si, cell: addr), f)) } }
        }
        found.sort { ($0.0.sheet, $0.0.cell.row, $0.0.cell.col) < ($1.0.sheet, $1.0.cell.row, $1.0.cell.col) }
        let all = found.map { $0.0 }
        let formulas = found.map { $0.1 }
        // Formula cells by sheet and column, rows ascending (they come sorted), with their ids: what a range holds.
        var index: [Int: [Int: (rows: [Int], ids: [Int])]] = [:]
        var nodes: [_Node] = []
        var ids: [_Node: Int] = [:]
        nodes.reserveCapacity(all.count * 2)
        for (i, k) in all.enumerated() {
            index[k.sheet, default: [:]][k.cell.col, default: ([], [])].rows.append(k.cell.row)
            index[k.sheet]![k.cell.col]!.ids.append(i)
            nodes.append(.cell(k)); ids[.cell(k)] = i
        }
        var seen: [Int] = Array(repeating: -1, count: all.count)       // the order the walk reached each node
        var low: [Int] = Array(repeating: 0, count: all.count)
        var onStack: [Bool] = Array(repeating: false, count: all.count)
        var selfLoop: [Bool] = Array(repeating: false, count: all.count)
        var readersOf: [[SheetCell]] = Array(repeating: [], count: all.count)   // who reads each range node
        func intern(_ n: _Node) -> Int {
            if let i = ids[n] { return i }
            let i = nodes.count
            nodes.append(n); ids[n] = i
            seen.append(-1); low.append(0); onStack.append(false); selfLoop.append(false); readersOf.append([])
            return i
        }

        func formulaCells(_ si: Int, _ r: CellRange) -> [Int] {
            guard let cols = index[si] else { return [] }
            var out: [Int] = []
            var colKeys = r.cols <= cols.count ? Array(r.left ... r.right).filter { cols[$0] != nil } : cols.keys.filter { $0 >= r.left && $0 <= r.right }
            colKeys.sort()
            for c in colKeys {
                let col = cols[c]!
                var lo = 0, hi = col.rows.count
                while lo < hi { let m = (lo + hi) / 2; if col.rows[m] < r.top { lo = m + 1 } else { hi = m } }
                while lo < col.rows.count, col.rows[lo] <= r.bottom {
                    out.append(col.ids[lo])
                    lo += 1
                }
            }
            return out
        }
        var nameParsed: [String: FormulaExpr?] = [:]
        func inputs(_ id: Int) -> [Int] {
            switch nodes[id] {
            case .range(let si, let r):
                var out: [Int] = []
                if r.isSingle { if let i = ids[.cell(SheetCell(sheet: si, cell: r.topLeft))] { out = [i] } }
                else { out = formulaCells(si, r) }
                // A spill over this range: its formula is an input too.
                for (anchor, spill) in _knownSpills[si] ?? [] where spill.intersects(r) {
                    if let i = ids[.cell(SheetCell(sheet: si, cell: anchor))] { out.append(i) }
                }
                return out
            case .cell(let k):
                let f = formulas[id]
                if Formula.isVolatile(f) { graph.volatile.insert(k) }
                var refs: [FormulaRef] = [], indexed: [FormulaRef] = []
                Formula.references(f, into: &refs, indexed: &indexed)
                // Defined names read cells too.
                var names: [String] = []
                Formula.names(f, into: &names)
                for n in names {
                    let nk = "\(k.sheet)|\(n)"
                    if nameParsed[nk] == nil { nameParsed[nk] = .some(book.nameText(n, sheet: k.sheet).flatMap { try? Formula.parse($0) }) }
                    if let e = nameParsed[nk]! {
                        if Formula.isVolatile(e) { graph.volatile.insert(k) }
                        Formula.references(Formula.shifted(e, rows: k.cell.row, cols: k.cell.col, wrapping: true), into: &refs, indexed: &indexed)
                    }
                }
                func read(_ ref: FormulaRef) -> Int? {
                    // (A sheet of another workbook is none of ours.)
                    if let n = ref.sheet, n.hasPrefix("[") { return nil }
                    let si = ref.sheet.flatMap { book.sheet(named: $0) } ?? k.sheet
                    guard si >= 0, si < book.sheets.count else { return nil }
                    let r = ref.range
                    if r.isSingle {
                        graph.cellReaders[SheetCell(sheet: si, cell: r.topLeft), default: []].append(k)
                    }
                    let i = intern(.range(si, r))
                    if !r.isSingle { readersOf[i].append(k) }
                    return i
                }
                // What INDEX picks from is read when it changes, but is not
                // walked for loops: a loop through the one cell it picks is
                // found as value() comes back to it.
                for ref in indexed { _ = read(ref) }
                return refs.compactMap(read)
            }
        }
        var graph = _Graph(order: [], formulaCells: Set(all))

        var order: [SheetCell] = []
        order.reserveCapacity(all.count)
        // The walk finds the loops too, whole (Tarjan's components): every
        // formula on one is circular, whichever of them a pass reaches
        // first. Found as value() re-entered a cell, only the stretch of
        // the loop that pass happened to walk was — a cell reading a loop
        // through a range showed 0 after one full pass and its sum after
        // the next (SheetsEngineTests' random edits, seed 80: A5's VLOOKUP
        // over A1:D12 and C8 reading C3's FILTER of A1:A12).
        var reached = 0
        var component: [Int] = []
        var cycle: Set<SheetCell> = []
        func reach(_ n: Int) {
            seen[n] = reached; low[n] = reached; reached += 1
            component.append(n); onStack[n] = true
        }
        for root in 0 ..< all.count {
            guard seen[root] < 0 else { continue }
            reach(root)
            var stack: [(node: Int, inputs: [Int], next: Int)] = [(root, inputs(root), 0)]
            while !stack.isEmpty {
                let top = stack.count - 1
                if stack[top].next < stack[top].inputs.count {
                    let node = stack[top].node
                    let child = stack[top].inputs[stack[top].next]
                    stack[top].next += 1
                    if child == node { selfLoop[node] = true }
                    if seen[child] < 0 {
                        reach(child)
                        stack.append((child, inputs(child), 0))
                    } else if onStack[child] {
                        low[node] = min(low[node], seen[child])
                    }
                } else {
                    let done = stack.removeLast().node
                    if case .cell(let k) = nodes[done] { order.append(k) }
                    if let parent = stack.last?.node { low[parent] = min(low[parent], low[done]) }
                    if low[done] == seen[done] {
                        var members: [Int] = []
                        while let w = component.popLast() {
                            onStack[w] = false
                            members.append(w)
                            if w == done { break }
                        }
                        if members.count > 1 || selfLoop[done] {
                            for w in members { if case .cell(let k) = nodes[w] { cycle.insert(k) } }
                        }
                    }
                }
            }
        }
        _cycle = cycle
        // Who reads which range, findable by column.
        for i0 in 0 ..< nodes.count {
            guard case .range(let si, let r) = nodes[i0], !readersOf[i0].isEmpty, !r.isSingle else { continue }
            let i = graph.ranges.count
            graph.ranges.append((si, r, readersOf[i0]))
            if r.cols > 64 { graph.wide.append(i); continue }
            for c in r.left ... r.right { graph.byColumn[si, default: [:]][c, default: []].append(i) }
        }
        graph.order = order
        _graph = graph
        return order
    }

    /// A cell's value, computing its formula if this pass has not yet.
    func value(_ sheet: Int, _ addr: CellAddress) -> CellValue {
        guard sheet >= 0, sheet < book.sheets.count else { return .error(.ref) }
        let ws = book.sheets[sheet]
        guard let cell = ws.cells[addr] else { return ws.spilled[addr] ?? .empty }
        guard let f = cell.formula, !storedValuesOnly else {
            return cell.value.isEmpty && cell.formula == nil ? (ws.spilled[addr] ?? cell.value) : cell.value
        }
        let key = SheetCell(sheet: sheet, cell: addr)
        if _done.contains(key) { return cell.value }
        if _visitingSet.contains(key), let at = _visiting.firstIndex(of: key) {
            if book.iterate {
                // Iterative calculation (File → Options → Formulas): the
                // cell's last value feeds the loop, and the pass repeats.
                _reentered.insert(key)
                return cell.value
            }
            // Every cell on the loop shows 0, as Excel's do.
            for k in _visiting[at...] { circular.insert(k) }
            return .number(0)
        }
        // On a loop: 0, as Excel shows every cell of one.
        if !book.iterate, _cycle.contains(key) {
            if let old = cell.spillRange { _unspill(ws, addr, old) }
            circular.insert(key)
            _done.insert(key)
            ws.cells[addr]?.value = .number(0)
            return .number(0)
        }
        _visiting.append(key)
        _visitingSet.insert(key)
        let ctx = EvalContext(engine: self, sheet: sheet, cell: addr, dynamic: cell.dynamic)
        // Whatever it spilled last time is cleared before it computes again.
        if let old = cell.spillRange { _unspill(ws, addr, old) }
        let result = evaluate(f, ctx)
        var v: CellValue
        // ({=…} over one cell computes as an array and shows one value; it does not spill.)
        let oneCell = cell.isLegacyArray && (cell.arrayRef.flatMap { CellRange($0) }?.isSingle ?? false)
        if cell.dynamic, !oneCell, let g = spillGrid(result, ctx), g.count > 1 || (g.first?.count ?? 0) > 1 {
            v = _spill(ws, sheet, addr, g)
        } else {
            v = scalar(result, ctx)
        }
        if circular.contains(key), !book.iterate { v = .number(0) }
        _visiting.removeLast()
        _visitingSet.remove(key)
        _done.insert(key)
        // A function we do not have: show what the file last computed.
        if v == .error(.name), let cached = cell.cached, Formula.usesUnknownFunction(f) { v = cached }
        // So does a legacy array formula's cell that is not dynamic here.
        if cell.arrayRef != nil, !cell.dynamic, let cached = cell.cached { v = cached }
        // And a reference into another workbook ([Book.xlsx]Sheet1!A1):
        // the link's last value, as Excel shows until it refreshes.
        if v == .error(.ref), let cached = cell.cached, Formula.referencesExternal(f) { v = cached }
        // An empty result of a formula shows as 0, as Excel's does.
        if v.isEmpty { v = .number(0) }
        ws.cells[addr]?.value = v
        return v
    }

    /// Evaluate a formula that is not in a cell (the formula bar's preview,
    /// a test), as if it were in `cell` on `sheet`.
    func evaluate(_ text: String, sheet: Int = 0, at cell: CellAddress = CellAddress(row: 0, col: 0), dynamic: Bool = false) -> CellValue {
        guard let f = try? Formula.parse(text) else { return .error(.name) }
        let ctx = EvalContext(engine: self, sheet: sheet, cell: cell, dynamic: dynamic)
        let v = scalar(evaluate(f, ctx), ctx)
        return v.isEmpty ? .number(0) : v
    }

    // MARK: Expressions

    func evaluate(_ e: FormulaExpr, _ ctx: EvalContext) -> EvalValue {
        switch e {
        case .number(let n, _): return .scalar(.number(n))
        case .text(let s): return .scalar(.text(s))
        case .bool(let b): return .scalar(.bool(b))
        case .error(let err): return .error(err)
        case .missing: return .scalar(.empty)
        case .paren(let x): return evaluate(x, ctx)
        case .ref(let r): return resolve(r, ctx)
        case .structured(let t): return resolveStructured(t, ctx)
        case .array(let rows): return .array(rows.map { $0.map { scalar(evaluate($0, ctx), ctx) } })
        case .name(let n):
            if let local = ctx.locals[n.uppercased()] { return local }
            if let target = book.nameText(n, sheet: ctx.sheet), target.containsSubstring("#REF!") { return .error(.ref) }
            if let v = externalNameCase(n, ctx) { return v }
            guard let target = book.nameText(n, sheet: ctx.sheet),
                  let parsed = try? Formula.parse(target) else {
                // A table's own name is its data rows (Table1 = Table1[]).
                if book.sheets.contains(where: { $0.tables.contains { $0.name.lowercased() == n.lowercased() } }) {
                    return resolveStructured(n + "[]", ctx)
                }
                return .error(.name)
            }
            // Its relative references are kept from A1 and read from the
            // cell that uses it, round the sheet's edge: lo-tdf171828's
            // `$G1048576` in G19 is G18, the row above.
            return evaluate(Formula.shifted(parsed, rows: ctx.cell.row, cols: ctx.cell.col, wrapping: true), ctx)
        case .negate(let x):
            let ex = evaluate(x, ctx)
            if ctx.dynamic, _isMulti(ex) {
                return _elementwise(ex, .scalar(.number(-1)), ctx) { self.binary(.mul, $0, $1) }
            }
            switch number(ex, ctx) {
            case .success(let n): return .number(-n)
            case .failure(let err): return .error(err)
            }
        case .plus(let x): return evaluate(x, ctx)
        case .percent(let x):
            switch number(evaluate(x, ctx), ctx) {
            case .success(let n): return .number(n / 100)
            case .failure(let err): return .error(err)
            }
        case .binary(let op, let a, let b):
            let ea = evaluate(a, ctx), eb = evaluate(b, ctx)
            if op == .intersect {
                // The cells two ranges share; #NULL! when they share none.
                guard case .range(let sa, let ra) = ea, case .range(let sb, let rb) = eb, sa == sb,
                      let r = ra.intersection(rb) else { return .error(.null) }
                return .range(sheet: sa, r)
            }
            if ctx.dynamic, _isMulti(ea) || _isMulti(eb) { return _elementwise(ea, eb, ctx) { self.binary(op, $0, $1) } }
            return binary(op, scalar(ea, ctx), scalar(eb, ctx))
        case .spill(let r):
            // The range the formula at r spilled over; #REF! if it has not.
            let si = r.sheet.flatMap { book.sheet(named: $0) } ?? ctx.sheet
            guard si >= 0, si < book.sheets.count, let anchor = r.start.row.flatMap({ row in r.start.col.map { CellAddress(row: row, col: $0) } }) else { return .error(.ref) }
            _ = value(si, anchor)
            guard let range = book.sheets[si].cells[anchor]?.spillRange else {
                return book.sheets[si].cells[anchor]?.formula != nil ? .range(sheet: si, CellRange(anchor)) : .error(.ref)
            }
            return .range(sheet: si, range)
        case .call(let name, let args):
            guard let f = SheetFunctions.table[name] ?? SheetFunctions.table[_stripPrefix(name)] else {
                if let lambda = _lambda(named: name) { return _callLambda(lambda, args, ctx) }
                return .error(.name)
            }
            return f(args, ctx)
        }
    }

    /// _xlfn.XLOOKUP → XLOOKUP (newer functions carry a prefix in files).
    /// A defined name whose formula is LAMBDA(params…, body), as Excel 365
    /// writes one (`_xlfn.LAMBDA(_xlpm.x, _xlpm.x*2)`): its parameters and body.
    private func _lambda(named name: String) -> (params: [String], body: FormulaExpr)? {
        guard let text = book.names[name.uppercased()], let e = try? Formula.parse(text),
              case .call(let f, let parts) = e, _stripPrefix(f.uppercased()) == "LAMBDA", let body = parts.last else { return nil }
        var params: [String] = []
        for p in parts.dropLast() {
            guard case .name(let n) = p else { return nil }
            params.append(n.uppercased())
        }
        return (params, body)
    }

    /// Call it: the arguments, evaluated where the call is, become the
    /// parameters in the body's scope. Excel's recursion limit is 1024, or
    /// less where the stack runs out first (Windows; StackRoom.swift).
    private func _callLambda(_ lambda: (params: [String], body: FormulaExpr), _ args: [FormulaExpr], _ ctx: EvalContext) -> EvalValue {
        guard args.count == lambda.params.count else { return .error(.value) }
        guard ctx.lambdaDepth < 1024, !StackRoom.low() else { return .error(.num) }
        var scope = ctx
        scope.lambdaDepth += 1
        for (p, a) in zip(lambda.params, args) { scope.locals[p] = evaluate(a, ctx) }
        return evaluate(lambda.body, scope)
    }

    private func _stripPrefix(_ n: String) -> String {
        for p in ["_XLFN._XLWS.", "_XLFN.", "_XLWS."] where n.hasPrefix(p) { return String(n.dropFirst(p.count)) }
        return n
    }

    /// `[1]Sheet` or `[file.xlsx]Sheet` → the linked book and its sheet.
    func externalSheet(_ name: String) -> (Int, Int)? {
        guard let close = name.firstIndex(of: "]") else { return nil }
        let key = String(name[name.index(after: name.startIndex) ..< close])
        let sheet = String(name[name.index(after: close)...])
        var bi: Int?
        if let n = Int(key) { bi = n >= 1 && n <= book.externals.count ? n - 1 : nil }
        else { bi = book.externals.firstIndex { $0.file.lowercased() == key.lowercased() } }
        guard let b = bi, let si = book.externals[b].sheetIndex(sheet) else { return nil }
        return (b, si)
    }

    /// A range of a linked book's saved cells (what it was when last read).
    /// The used extent of each linked sheet, found once (the linked cells never change).
    private var _externalRanges: [String: EvalValue] = [:]
    private var _externalBounds: [Int: (Int, Int)] = [:]

    func externalValue(_ bi: Int, _ si: Int, _ r: FormulaRef) -> EvalValue {
        let cells = book.externals[bi].cells[si] ?? [:]
        let rng = r.range
        // A whole column or row asks Excel's own implicit intersection and
        // the whole sheet: only the cell's saved value tells (#REF! here).
        if rng.top == 0 && rng.bottom == CellAddress.maxRows - 1 || rng.left == 0 && rng.right == CellAddress.maxCols - 1 { return .error(.ref) }
        if r.isCell { return .scalar(cells[rng.topLeft] ?? .empty) }
        let bkey = bi &* 100_000 &+ si
        let bounds: (Int, Int)
        if let k = _externalBounds[bkey] { bounds = k } else {
            bounds = (cells.keys.map { $0.row }.max() ?? 0, cells.keys.map { $0.col }.max() ?? 0)
            _externalBounds[bkey] = bounds
        }
        let maxRow = bounds.0, maxCol = bounds.1
        let bottom = min(rng.bottom, max(maxRow, rng.top)), right = min(rng.right, max(maxCol, rng.left))
        let rkey = "\(bi),\(si),\(rng.top),\(rng.left),\(bottom),\(right)"
        if let hit = _externalRanges[rkey] { return hit }
        var rows: [[CellValue]] = []
        for row in rng.top ... bottom {
            rows.append((rng.left ... right).map { cells[CellAddress(row: row, col: $0)] ?? .empty })
        }
        _externalRanges[rkey] = .array(rows)
        return .array(rows)
    }

    /// The `.name` case's external-link lookups, kept out of `evaluate` so its stack frame stays small
    /// (a runaway LAMBDA recursion must reach its depth limit before the stack ends).
    @inline(never)
    func externalNameCase(_ n: String, _ ctx: EvalContext) -> EvalValue? {
        if n.hasPrefix("[") || n.hasPrefix("'["), let v = externalName(n) { return v }
        if let target = book.nameText(n, sheet: ctx.sheet), let v = externalName(target) { return v }
        return nil
    }

    /// A defined name written `[1]!Name`: the linked book's own name.
    func externalName(_ target: String) -> EvalValue? {
        var target = target
        if target.hasPrefix("'[") { target.removeFirst() }
        guard target.hasPrefix("["), let close = target.firstIndex(of: "]"),
              let n = Int(target[target.index(after: target.startIndex) ..< close]),
              n >= 1, n <= book.externals.count else { return nil }
        var rest = String(target[target.index(after: close)...])
        // [1]!Name, or a sheet's own name: [1]Defines!Name.
        if let bang = rest.lastIndex(of: "!") { rest = String(rest[rest.index(after: bang)...]) }
        guard var to = book.externals[n - 1].names[rest.uppercased()] else { return nil }
        if to.hasPrefix("=") { to.removeFirst() }
        guard let parsed = try? Formula.parse(to), case .ref(var r) = parsed, let sn = r.sheet,
              let si = book.externals[n - 1].sheetIndex(sn) else { return nil }
        r.sheet = nil
        return externalValue(n - 1, si, r)
    }

    func resolve(_ r: FormulaRef, _ ctx: EvalContext) -> EvalValue {
        var sheet = ctx.sheet
        if let name = r.sheet {
            if name.hasPrefix("["), let (bi, si) = externalSheet(name), !book.externals[bi].cells.isEmpty {
                return externalValue(bi, si, r)
            }
            guard let i = book.sheet(named: name) else { return .error(.ref) }
            sheet = i
        }
        if r.isCell, let row = r.start.row, let col = r.start.col {
            return .scalar(value(sheet, CellAddress(row: row, col: col)))
        }
        return .range(sheet: sheet, r.range)
    }

    /// One value from anything: a range in a single cell's place gives the
    /// cell in the formula's row or column (Excel's implicit intersection).
    func scalar(_ v: EvalValue, _ ctx: EvalContext) -> CellValue {
        switch v {
        case .scalar(let s): return s
        case .array(let rows): return rows.first?.first ?? .empty
        case .range(let sheet, let r):
            if r.isSingle { return value(sheet, r.topLeft) }
            if r.cols == 1, ctx.cell.row >= r.top, ctx.cell.row <= r.bottom {
                return value(sheet, CellAddress(row: ctx.cell.row, col: r.left))
            }
            if r.rows == 1, ctx.cell.col >= r.left, ctx.cell.col <= r.right {
                return value(sheet, CellAddress(row: r.top, col: ctx.cell.col))
            }
            return .error(.value)
        }
    }

    // MARK: Coercion

    func number(_ v: EvalValue, _ ctx: EvalContext) -> Result<Double, ExcelError> {
        CalcEngine.toNumber(scalar(v, ctx))
    }

    static func toNumber(_ v: CellValue) -> Result<Double, ExcelError> {
        switch v {
        case .number(let n): return .success(n)
        case .bool(let b): return .success(b ? 1 : 0)
        case .empty: return .success(0)
        case .error(let e): return .failure(e)
        case .text(let s):
            if let n = InputParser.number(s)?.value { return .success(n) }
            return .failure(.value)
        }
    }

    static func toText(_ v: CellValue) -> Result<String, ExcelError> {
        switch v {
        case .number(let n): return .success(NumberFormat.full(n))
        case .text(let s): return .success(s)
        case .bool(let b): return .success(b ? "TRUE" : "FALSE")
        case .empty: return .success("")
        case .error(let e): return .failure(e)
        }
    }

    static func toBool(_ v: CellValue) -> Result<Bool, ExcelError> {
        switch v {
        case .bool(let b): return .success(b)
        case .number(let n): return .success(n != 0)
        case .empty: return .success(false)
        case .error(let e): return .failure(e)
        case .text(let s):
            switch s.uppercased() {
            case "TRUE": return .success(true)
            case "FALSE": return .success(false)
            default: return .failure(.value)
            }
        }
    }

    // MARK: Operators

    func binary(_ op: BinaryOp, _ a: CellValue, _ b: CellValue) -> EvalValue {
        if let e = a.error { return .error(e) }
        if let e = b.error { return .error(e) }
        switch op {
        case .concat:
            guard case .success(let x) = CalcEngine.toText(a), case .success(let y) = CalcEngine.toText(b) else {
                return .error(.value)
            }
            return .scalar(.text(x + y))
        case .eq, .ne, .lt, .gt, .le, .ge:
            let c = CalcEngine.compare(a, b)
            let r: Bool
            switch op {
            case .eq: r = c == 0
            case .ne: r = c != 0
            case .lt: r = c < 0
            case .gt: r = c > 0
            case .le: r = c <= 0
            default: r = c >= 0
            }
            return .scalar(.bool(r))
        default:
            let x: Double, y: Double
            switch CalcEngine.toNumber(a) { case .success(let n): x = n; case .failure(let e): return .error(e) }
            switch CalcEngine.toNumber(b) { case .success(let n): y = n; case .failure(let e): return .error(e) }
            switch op {
            case .add: return .number(x + y)
            case .sub: return .number(x - y)
            case .mul: return .number(x * y)
            case .div: return y == 0 ? .error(.div0) : .number(x / y)
            case .pow:
                if x == 0 && y < 0 { return .error(.div0) }
                if x < 0 && y != y.rounded() { return .error(.num) }
                return .number(pow(x, y))
            default: return .error(.value)
            }
        }
    }

    /// Excel's ordering for comparisons and sorting: numbers < text <
    /// booleans, text case-insensitively; an empty cell is 0, "" or FALSE
    /// to match the other side.
    /// Case-insensitive order of two all-ASCII strings with no allocation (the same order as comparing their
    /// lowercased() forms); nil when the first differing byte, or a tail after an equal prefix, is non-ASCII, so the caller takes the Unicode path.
    static func asciiCompareFolded(_ x: String, _ y: String) -> Int? {
        var x = x, y = y
        return x.withUTF8 { a in y.withUTF8 { b -> Int? in
            let n = min(a.count, b.count)
            var i = 0
            while i < n {
                var p = a[i], q = b[i]
                if p == q { i += 1; continue }   // identical bytes fold identically, accented or not
                if p >= 0x80 || q >= 0x80 { return nil }
                if p >= 0x41 && p <= 0x5A { p += 32 }
                if q >= 0x41 && q <= 0x5A { q += 32 }
                if p != q {
                    // a later non-ASCII byte cannot change an already decided order
                    return p < q ? -1 : 1
                }
                i += 1
            }
            // equal prefix: any non-ASCII byte in the tails needs the Unicode path
            for j in n..<a.count where a[j] >= 0x80 { return nil }
            for j in n..<b.count where b[j] >= 0x80 { return nil }
            return a.count == b.count ? 0 : (a.count < b.count ? -1 : 1)
        } }
    }

    static func compare(_ a: CellValue, _ b: CellValue) -> Int {
        func rank(_ v: CellValue) -> Int {
            switch v {
            case .number, .empty: return 0
            case .text: return 1
            case .bool: return 2
            case .error: return 3
            }
        }
        var a = a, b = b
        if a.isEmpty {
            switch b { case .text: a = .text(""); case .bool: a = .bool(false); default: a = .number(0) }
        }
        if b.isEmpty {
            switch a { case .text: b = .text(""); case .bool: b = .bool(false); default: b = .number(0) }
        }
        let ra = rank(a), rb = rank(b)
        if ra != rb { return ra < rb ? -1 : 1 }
        switch (a, b) {
        case (.number(let x), .number(let y)):
            // Excel compares to 15 significant digits: 0.1+0.2 = 0.3 is TRUE.
            if x == y || abs(x - y) <= max(abs(x), abs(y)) * 1e-15 { return 0 }
            return x < y ? -1 : 1
        case (.text(let x), .text(let y)):
            if x.isEmpty || y.isEmpty { return x.isEmpty ? (y.isEmpty ? 0 : -1) : 1 }
            if x.utf8.count == y.utf8.count, x.utf8.elementsEqual(y.utf8) { return 0 }
            if let r = CalcEngine.asciiCompareFolded(x, y) { return r }
            let lx = x.lowercased(), ly = y.lowercased()
            return lx < ly ? -1 : (lx > ly ? 1 : 0)
        case (.bool(let x), .bool(let y)): return x == y ? 0 : (!x ? -1 : 1)
        default: return 0
        }
    }

    // MARK: Ranges

    /// Every value in a range, row by row; empty cells included when asked.
    func values(_ sheet: Int, _ r: CellRange, includeEmpty: Bool = false) -> [CellValue] {
        guard sheet >= 0, sheet < book.sheets.count else { return [] }
        let ws = book.sheets[sheet]
        let area = r.area
        if !includeEmpty && area > ws.cells.count * 2 {
            // A big range over a sparse sheet: walk the cells that exist,
            // and those a formula spills into (left out, SUM(A1:C11) over
            // SEQUENCE(2) changed as an unrelated cell was typed, the
            // sheet then no longer sparse enough for this path).
            let held = ws.cells.keys.filter { r.contains($0) } + ws.spilled.keys.filter { r.contains($0) && ws.cells[$0] == nil }
            return held.sorted().map { value(sheet, $0) }
        }
        let used = usedExtent(sheet)
        let bottom = includeEmpty ? r.bottom : min(r.bottom, used.row)
        let right = includeEmpty ? r.right : min(r.right, used.col)
        guard bottom >= r.top, right >= r.left else { return [] }
        var out: [CellValue] = []
        out.reserveCapacity((bottom - r.top + 1) * (right - r.left + 1))
        for row in r.top ... bottom {
            for col in r.left ... right {
                let v = value(sheet, CellAddress(row: row, col: col))
                if includeEmpty || !v.isEmpty { out.append(v) }
            }
        }
        return out
    }

    /// A range or array as a grid of values, empties included — for
    /// lookups and INDEX, which address by position. Clipped to the
    /// sheet's used area (a whole column has a million rows).
    // MARK: Dynamic arrays

    func _isMulti(_ v: EvalValue) -> Bool {
        switch v {
        case .array(let rows): return rows.count > 1 || (rows.first?.count ?? 0) > 1
        case .range(_, let r): return !r.isSingle
        case .scalar: return false
        }
    }

    /// Every cell of a range (up to 100,000; a bigger one stops at the used
    /// area), or an array's rows, or a scalar as 1×1.
    func gridFull(_ v: EvalValue, _ ctx: EvalContext) -> [[CellValue]] {
        guard case .range(let sheet, let r) = v else { return grid(v, ctx) }
        guard sheet >= 0, sheet < book.sheets.count else { return [[.error(.ref)]] }
        if r.area > 100_000 { return grid(v, ctx) }
        return (r.top ... r.bottom).map { row in (r.left ... r.right).map { col in value(sheet, CellAddress(row: row, col: col)) } }
    }

    /// `f` over two arrays, cell by cell: a one-row or one-column side
    /// stretches across the other; past either's end is #N/A.
    func _elementwise(_ a: EvalValue, _ b: EvalValue, _ ctx: EvalContext, _ f: (CellValue, CellValue) -> EvalValue) -> EvalValue {
        let ga = gridFull(a, ctx), gb = gridFull(b, ctx)
        let rows = max(ga.count, gb.count), cols = max(ga.first?.count ?? 0, gb.first?.count ?? 0)
        func at(_ g: [[CellValue]], _ r: Int, _ c: Int) -> CellValue {
            let rr = g.count == 1 ? 0 : r, cc = (g.first?.count ?? 0) == 1 ? 0 : c
            guard rr < g.count, cc < g[rr].count else { return .error(.na) }
            return g[rr][cc]
        }
        return .array((0 ..< rows).map { r in (0 ..< cols).map { c in scalar(f(at(ga, r, c), at(gb, r, c)), ctx) } })
    }

    /// A dynamic formula's result as rows to spill, when it is more than one cell.
    func spillGrid(_ v: EvalValue, _ ctx: EvalContext) -> [[CellValue]]? {
        switch v {
        case .scalar: return nil
        case .array(let rows): return rows.isEmpty ? nil : rows
        case .range(_, let r): return r.isSingle ? nil : gridFull(v, ctx)
        }
    }

    /// Spill `g` from `anchor`: its value is the top-left; the rest go into
    /// cells that must be empty, else the anchor is #SPILL!.
    private func _spill(_ ws: Worksheet, _ sheet: Int, _ anchor: CellAddress, _ g: [[CellValue]]) -> CellValue {
        let rows = g.count, cols = g.map(\.count).max() ?? 1
        guard anchor.row + rows <= CellAddress.maxRows, anchor.col + cols <= CellAddress.maxCols else { return .error(.spill) }
        let range = CellRange(top: anchor.row, left: anchor.col, bottom: anchor.row + rows - 1, right: anchor.col + cols - 1)
        for row in range.top ... range.bottom {
            for col in range.left ... range.right {
                let a = CellAddress(row: row, col: col)
                if a == anchor { continue }
                if let c = ws.cells[a], !c.input.isEmpty || c.formula != nil { return .error(.spill) }
                if ws.spilled[a] != nil { return .error(.spill) }
            }
        }
        for (r, row) in g.enumerated() {
            for (c, v) in row.enumerated() where !(r == 0 && c == 0) {
                ws.spilled[CellAddress(row: anchor.row + r, col: anchor.col + c)] = v.isEmpty ? .number(0) : v
            }
        }
        ws.cells[anchor]?.spillRange = range
        spillsChanged = true
        return g[0].first ?? .empty
    }

    private func _unspill(_ ws: Worksheet, _ anchor: CellAddress, _ range: CellRange) {
        for row in range.top ... range.bottom {
            for col in range.left ... range.right where !(row == anchor.row && col == anchor.col) {
                ws.spilled[CellAddress(row: row, col: col)] = nil
            }
        }
        ws.cells[anchor]?.spillRange = nil
        spillsChanged = true
    }

    private var _knownSpills: [Int: [(CellAddress, CellRange)]] = [:]

    private func _spillSignature(_ spills: [Int: [(CellAddress, CellRange)]]) -> [Int] {
        var sig: [Int] = []
        for (si, l) in spills.sorted(by: { $0.key < $1.key }) {
            for (a, r) in l.sorted(by: { ($0.0.row, $0.0.col) < ($1.0.row, $1.0.col) }) { sig += [si, a.row, a.col, r.top, r.left, r.bottom, r.right] }
        }
        return sig
    }

    private func _collectSpills() -> [Int: [(CellAddress, CellRange)]] {
        var out: [Int: [(CellAddress, CellRange)]] = [:]
        for (si, sheet) in book.sheets.enumerated() {
            for (a, cell) in sheet.cells { if let r = cell.spillRange { out[si, default: []].append((a, r)) } }
        }
        return out
    }

    /// A spill appeared, moved or went this pass.
    private(set) var spillsChanged = false

    func grid(_ v: EvalValue, _ ctx: EvalContext) -> [[CellValue]] {
        switch v {
        case .scalar(let s): return [[s]]
        case .array(let a): return a
        case .range(let sheet, let r):
            guard sheet >= 0, sheet < book.sheets.count else { return [[.error(.ref)]] }
            let used = usedExtent(sheet)
            let bottom = min(r.bottom, max(used.row, r.top))
            let right = min(r.right, max(used.col, r.left))
            return (r.top ... bottom).map { row in
                (r.left ... right).map { col in value(sheet, CellAddress(row: row, col: col)) }
            }
        }
    }
}

/// How Excel reads what is typed into a cell: numbers (with thousands
/// separators, a currency sign, a percent sign, scientific notation),
/// booleans, errors, dates and times; anything else is text, and a
/// leading apostrophe forces text.
enum InputParser {
    enum Parsed: Equatable {
        case value(CellValue, format: String?)
    }

    /// A number in `text`, and the format it implies ("0%", "$#,##0.00",
    /// "m/d/yyyy"…) when it implies one.
    static func number(_ text: String) -> (value: Double, format: String?)? {
        var s = text.trimmingWhitespace()
        guard !s.isEmpty else { return nil }
        var negative = false
        if s.hasPrefix("(") && s.hasSuffix(")") { negative = true; s = String(s.dropFirst().dropLast()) }
        if s.hasPrefix("-") { negative.toggle(); s.removeFirst() }
        else if s.hasPrefix("+") { s.removeFirst() }
        var currency = false
        if s.hasPrefix("$") { currency = true; s.removeFirst() }
        if s.hasPrefix("-") && !negative { negative = true; s.removeFirst() }
        var percent = false
        if s.hasSuffix("%") { percent = true; s.removeLast() }
        let hadComma = s.containsSubstring(",")
        if hadComma {
            // Commas only as thousands separators: groups of three.
            let intPart = s.split(separator: ".", maxSplits: 1).first.map(String.init) ?? s
            let groups = intPart.split(separator: ",", omittingEmptySubsequences: false)
            guard groups.count > 1, groups.dropFirst().allSatisfy({ $0.count == 3 }),
                  let f = groups.first, !f.isEmpty, f.count <= 3 else { return nil }
            s = s.replacingAll(",", with: "")
        }
        guard !s.isEmpty, s.allSatisfy({ $0.isNumber || $0 == "." || $0 == "e" || $0 == "E" || $0 == "+" || $0 == "-" }),
              s.first!.isNumber || s.first == ".", let v = Double(s) else {
            return _dateOrTime(text).map { ($0.0, $0.1) }
        }
        var value = negative ? -v : v
        if percent { value /= 100 }
        let decimals = s.split(separator: ".").count > 1 && !s.lowercased().containsSubstring("e")
            ? s.split(separator: ".")[1].count : 0
        var format: String? = nil
        if percent { format = decimals > 0 ? "0." + String(repeating: "0", count: decimals) + "%" : "0%" }
        else if currency { format = decimals > 0 ? "$#,##0.00" : "$#,##0" }
        else if hadComma { format = decimals > 0 ? "#,##0.00" : "#,##0" }
        else if s.lowercased().containsSubstring("e") { format = "0.00E+00" }
        return (value, format)
    }

    /// Dates as m/d/yyyy, m/d, yyyy-mm-dd and d-mmm-yyyy; times as h:mm,
    /// h:mm:ss, with AM/PM. The US order, as Excel's en-US default.
    private static func _dateOrTime(_ text: String) -> (Double, String)? {
        let t = text.trimmingWhitespace()
        // Time.
        var timePart = t.lowercased()
        var pm: Bool? = nil
        if timePart.hasSuffix(" am") || timePart.hasSuffix("am") {
            pm = false; timePart = String(timePart.dropLast(timePart.hasSuffix(" am") ? 3 : 2))
        } else if timePart.hasSuffix(" pm") || timePart.hasSuffix("pm") {
            pm = true; timePart = String(timePart.dropLast(timePart.hasSuffix(" pm") ? 3 : 2))
        }
        let tp = timePart.split(separator: ":")
        if tp.count >= 2, tp.count <= 3, tp.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber } }),
           var h = Int(tp[0]), let m = Int(tp[1]), m < 60 {
            let sec = tp.count == 3 ? Int(tp[2]) ?? 0 : 0
            if let pm { guard h >= 1 && h <= 12 else { return nil }; h = h % 12 + (pm ? 12 : 0) }
            let v = (Double(h) * 3600 + Double(m) * 60 + Double(sec)) / 86400
            let f = pm != nil ? (tp.count == 3 ? "h:mm:ss AM/PM" : "h:mm AM/PM") : (tp.count == 3 ? "h:mm:ss" : "h:mm")
            return (v, f)
        }
        // m/d/yyyy or m/d.
        let slash = t.split(separator: "/")
        if slash.count == 2 || slash.count == 3, slash.allSatisfy({ $0.allSatisfy { $0.isNumber } && !$0.isEmpty }),
           let m = Int(slash[0]), let d = Int(slash[1]), (1 ... 12).contains(m), (1 ... 31).contains(d) {
            var y = slash.count == 3 ? Int(slash[2]) ?? 0 : _currentYear()
            if slash.count == 3 && slash[2].count <= 2 { y += y < 30 ? 2000 : 1900 }
            guard _valid(y, m, d) else { return nil }
            return (ExcelDate.serial(y, m, d), slash.count == 3 ? "m/d/yyyy" : "d-mmm")
        }
        // yyyy-mm-dd.
        let dash = t.split(separator: "-")
        if dash.count == 3, dash[0].count == 4, dash.allSatisfy({ $0.allSatisfy { $0.isNumber } && !$0.isEmpty }),
           let y = Int(dash[0]), let m = Int(dash[1]), let d = Int(dash[2]), _valid(y, m, d) {
            // Shown in the short-date form, as Excel's en-US default turns
            // it (and as 2026-03-04 is too wide for a default column).
            return (ExcelDate.serial(y, m, d), "m/d/yyyy")
        }
        // d-mmm-yyyy, d mmm yyyy.
        let words = t.split(whereSeparator: { $0 == "-" || $0 == " " })
        if words.count == 3, let d = Int(words[0]), let m = _month(String(words[1])), let y = Int(words[2]) {
            let yy = words[2].count <= 2 ? y + (y < 30 ? 2000 : 1900) : y
            if _valid(yy, m, d) { return (ExcelDate.serial(yy, m, d), "d-mmm-yy") }
        }
        return nil
    }

    private static func _valid(_ y: Int, _ m: Int, _ d: Int) -> Bool {
        guard y >= 1900, y <= 9999, (1 ... 12).contains(m), d >= 1 else { return false }
        let days = [31, (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return d <= days[m - 1]
    }

    private static func _month(_ s: String) -> Int? {
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        let l = s.lowercased()
        guard l.count >= 3 else { return nil }
        return names.firstIndex { l.hasPrefix($0) }.map { $0 + 1 }
    }

    private static func _currentYear() -> Int { ExcelDate.ymd(ExcelDate.now()).0 }

    /// What typing `text` into a cell stores: a value and the format it
    /// implies, or nil for a formula (the caller parses it).
    static func parse(_ text: String) -> (value: CellValue, format: String?)? {
        if text.hasPrefix("=") && text.count > 1 { return nil }
        if text.isEmpty { return (.empty, nil) }
        if text.hasPrefix("'") { return (.text(String(text.dropFirst())), nil) }
        switch text.uppercased() {
        case "TRUE": return (.bool(true), nil)
        case "FALSE": return (.bool(false), nil)
        default: break
        }
        if let e = ExcelError(rawValue: text.uppercased()) { return (.error(e), nil) }
        if let n = number(text) { return (.number(n.value), n.format) }
        return (.text(text), nil)
    }
}
