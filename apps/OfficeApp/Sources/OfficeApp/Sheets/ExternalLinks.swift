// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Data > Edit Links: the workbooks this one reads values from (its externalLink parts), with Change Source and Break Link.
// Values are not re-read from the linked files here: a link shows the values the file saved, as Excel does until Update Values.

import Foundation

extension ExternalBook {
    /// The linked file's name as Edit Links lists it: the last part of its path, whichever slash the path uses.
    static func fileName(_ target: String) -> String {
        var name = Substring(target)
        if let i = name.lastIndex(where: { $0 == "/" || $0 == "\\" }) { name = name[name.index(after: i)...] }
        return String(name).replacingAll("%20", with: " ")
    }
    var shownName: String { ExternalBook.fileName(target.isEmpty ? file : target) }
}

extension WorkbookController {
    /// The linked book a sheet name such as `[2]Sales` or `[Book2.xlsx]Sales` (or a name `[2]!Rate`) points into: its index in
    /// `book.externals`. Nil for a sheet of this workbook.
    func externalBookIndex(_ text: String) -> Int? {
        var t = Substring(text)
        if t.hasPrefix("'") { t = t.dropFirst() }
        guard t.hasPrefix("["), let close = t.firstIndex(of: "]") else { return nil }
        let key = String(t[t.index(after: t.startIndex) ..< close])
        if let n = Int(key) { return n >= 1 && n <= book.externals.count ? n - 1 : nil }
        return book.externals.firstIndex { $0.file.lowercased() == key.lowercased() || $0.shownName.lowercased() == key.lowercased() }
    }

    /// `text` (a sheet or name that starts `[k]`) with its book number moved down by one when it is past `n` (1-based).
    private func _renumbered(_ text: String, after n: Int) -> String {
        let quoted = text.hasPrefix("'")
        let t = quoted ? String(text.dropFirst()) : text
        guard t.hasPrefix("["), let close = t.firstIndex(of: "]"), let k = Int(t[t.index(after: t.startIndex) ..< close]), k > n else { return text }
        return (quoted ? "'" : "") + "[\(k - 1)" + t[close...]
    }

    /// Whether formula `e` reads linked book `bi` (a reference into one of its sheets, or one of its names).
    private func _reads(_ e: FormulaExpr, book bi: Int) -> Bool {
        switch e {
        case .ref(let r), .spill(let r): return r.sheet.flatMap { externalBookIndex($0) } == bi
        case .name(let n): return externalBookIndex(n) == bi
        case .negate(let x), .plus(let x), .percent(let x), .paren(let x): return _reads(x, book: bi)
        case .binary(_, let a, let b): return _reads(a, book: bi) || _reads(b, book: bi)
        case .call(_, let args): return args.contains { _reads($0, book: bi) }
        case .array(let rows): return rows.contains { $0.contains { _reads($0, book: bi) } }
        default: return false
        }
    }

    /// The cells whose formulas read linked book `bi`, on every sheet.
    func cellsReadingLink(_ bi: Int) -> Int {
        var n = 0
        for ws in book.sheets {
            for (_, c) in ws.cells {
                if let f = c.formula { if _reads(f, book: bi) { n += 1 } } else if let raw = c.rawFormula, _rawReads(raw, bi) { n += 1 }
            }
        }
        return n
    }

    /// A formula kept as the file wrote it (one this engine cannot parse) reads book `bi` when it names `[k]` for it.
    private func _rawReads(_ raw: String, _ bi: Int) -> Bool {
        raw.containsSubstring("[\(bi + 1)]") || (!book.externals[bi].file.isEmpty && raw.lowercased().containsSubstring("[" + book.externals[bi].file.lowercased() + "]"))
    }

    /// Change Source: link `bi` now points at `path` (as typed: a file name, a relative or full path). The values it shows stay
    /// the ones saved, until the link is updated in Excel. One undo step; false for an empty path.
    @discardableResult
    func changeLinkSource(_ bi: Int, to path: String) -> Bool {
        var p = path
        while p.hasPrefix(" ") { p.removeFirst() }
        while p.hasSuffix(" ") { p.removeLast() }
        guard book.externals.indices.contains(bi), !p.isEmpty, p != book.externals[bi].target else { return false }
        structural {
            book.externals[bi].target = p
            book.externals[bi].file = String(p.split(separator: "/").last ?? "")
        }
        return true
    }

    /// Break Link: every formula that reads linked book `bi` becomes the value it shows, the link leaves the workbook, and the
    /// links after it move up a number (`[3]` becomes `[2]`). A defined name or rule that pointed into it becomes #REF!.
    /// One undo step.
    func breakLink(_ bi: Int) {
        guard book.externals.indices.contains(bi) else { return }
        structural {
            for ws in book.sheets {
                for (a, c) in ws.cells {
                    let reads = c.formula.map { _reads($0, book: bi) } ?? c.rawFormula.map { _rawReads($0, bi) } ?? false
                    guard reads else { continue }
                    var cell = c
                    let v = c.value
                    cell.formula = nil
                    cell.rawFormula = nil
                    cell.arrayRef = nil
                    cell.spillRange = nil
                    cell.dynamic = false
                    cell.cached = nil
                    cell.input = Cell.text(of: v)
                    cell.value = v
                    ws.cells[a] = cell
                }
            }
            let n = bi + 1
            _rewriteFormulas { r, _ in
                guard let s = r.sheet, s.hasPrefix("[") || s.hasPrefix("'[") else { return r }
                if externalBookIndex(s) == bi { return nil }
                var r = r
                r.sheet = _renumbered(s, after: n)
                return r
            }
            for ws in book.sheets {
                for (a, c) in ws.cells {
                    guard let f = c.formula else { continue }
                    let g = Self._mapNames(f) { self._renumbered($0, after: n) }
                    if g != f { ws.cells[a]?.formula = g; ws.cells[a]?.input = Formula.text(g) }
                }
            }
            book.externals.remove(at: bi)
        }
    }
}
