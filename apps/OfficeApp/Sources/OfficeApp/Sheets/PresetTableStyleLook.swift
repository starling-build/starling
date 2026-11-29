/// The built-in table and pivot styles of PresetTableStyles.swift, read
/// once and resolved against a workbook's theme.
enum PresetTableStyles {
    /// One element's format: a fill, a font colour, bold, and rules by
    /// side (t b l r, and h v between cells), each a colour and a weight
    /// (1 thin, 2 medium, 3 thick, 4 double). A colour is a theme index
    /// and a tint; a rule with no colour clears that side.
    struct Part {
        var fill: (Int, Double)? = nil
        var color: (Int, Double)? = nil
        var bold: Bool? = nil
        var rules: [Character: ((Int, Double), Int)?] = [:]
    }

    static let all: [String: [String: Part]] = {
        var out: [String: [String: Part]] = [:]
        for line in PresetTableStyleData.text {
            let fields = line.split(separator: "|", omittingEmptySubsequences: false)
            guard let name = fields.first else { continue }
            var parts: [String: Part] = [:]
            for f in fields.dropFirst() {
                guard let eq = f.firstIndex(of: "=") else { continue }
                var p = Part()
                for tok in f[f.index(after: eq)...].split(separator: " ") {
                    switch tok.first {
                    case "F": p.fill = colour(tok.dropFirst())
                    case "C": p.color = colour(tok.dropFirst())
                    case "B": p.bold = true
                    case let side?:
                        // The side, its weight (0: none), then its colour (none: automatic).
                        let rest = tok.dropFirst(2), w = tok.dropFirst().first
                        if w == "0" { p.rules[side] = .some(nil); break }
                        let c = rest.first == "=" ? colour(rest.dropFirst()) ?? (1, 0) : (1, 0)
                        p.rules[side] = .some((c, w == "d" ? 4 : w.flatMap { Int(String($0)) } ?? 1))
                    case nil: break
                    }
                }
                parts[String(f[..<eq])] = p
            }
            out[String(name)] = parts
        }
        return out
    }()

    private static func colour(_ s: Substring) -> (Int, Double)? {
        let bits = s.split(separator: ":")
        guard let t = bits.first.flatMap({ Int($0) }) else { return nil }
        return (t, bits.count > 1 ? Double(bits[1]) ?? 0 : 0)
    }

    static func resolve(_ c: (Int, Double), theme: [UInt32]) -> UInt32 {
        let base: UInt32 = c.0 < theme.count ? theme[c.0] : (c.0 == 0 ? 0xFFFFFF : 0)
        return c.1 == 0 ? base : Xlsx._tinted(base, c.1)
    }

    /// Lays a style's parts over a cell, in order (a later part wins), each
    /// with the range it spans: its rules at that range's edges, and its
    /// between-cell rules inside it. Text in the theme's dark colour is
    /// left automatic, so it stays readable in the dark theme.
    static func look(_ parts: [String: Part], _ regions: [(String, CellRange)], _ a: CellAddress, theme: [UInt32]) -> TableCellLook {
        var x = TableCellLook()
        for (type, g) in regions {
            guard let p = parts[type] else { continue }
            if let f = p.fill { x.fill = resolve(f, theme: theme) }
            if let b = p.bold { x.bold = b }
            if let c = p.color { x.color = c.0 == 1 && c.1 == 0 ? nil : resolve(c, theme: theme) }
            func rule(_ edge: Bool, _ outer: Character, _ inner: Character, _ side: Character, _ set: (UInt32?) -> Void) {
                guard let r = p.rules[edge ? outer : inner] else { return }
                set(r.map { resolve($0.0, theme: theme) })
                x.weights[side] = r.map { $0.1 } ?? 1
            }
            rule(a.row == g.top, "t", "h", "t") { x.top = $0 }
            rule(a.row == g.bottom, "b", "h", "b") { x.bottom = $0 }
            rule(a.col == g.left, "l", "v", "l") { x.left = $0 }
            rule(a.col == g.right, "r", "v", "r") { x.right = $0 }
        }
        return x
    }
}
