import Foundation

extension RichDocument {
    /// The paragraphs of the cell of table `table` that covers grid row `row` and grid column `column`: a cell merged
    /// across columns (span) or down rows (rowSpan) answers for every position it covers. Empty when no cell covers it.
    public func cellParagraphs(table: String, row: Int, column: Int) -> [Int] {
        var top: CellRef?
        var out: [Int] = []
        for i in paragraphs(inTable: table) {
            guard let c = paragraphs[i].cell else { continue }
            let covers = (c.row ... c.row + max(1, c.rowSpan) - 1).contains(row) && (c.column ..< c.column + max(1, c.span)).contains(column)
            if top == nil, covers { top = c }
            if let t = top, c.row == t.row, c.column == t.column { out.append(i) }
        }
        return out
    }
}
