// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-OB-5: Insert > Equation in Word. An equation is its OMML (`m:oMath`, or `m:oMathPara` for one on a line of its own),
// kept as written and drawn by `WriterMath`, exactly as an equation read from a file: it stands in the text as one
// character, and the writer puts the markup back in the paragraph unchanged.

import Foundation
import OfficeText

enum WordEquationInsert {
    /// The object for the equation `omml` at `size` points (where its runs name no size), laid out and registered with
    /// `WriterMath`; nil when the markup is not one `m:oMath` or `m:oMathPara`.
    static func attachment(_ omml: String, size: Double) -> ImageAttachment? {
        guard let node = XNode.parse(Data(omml.utf8)), node.name == "m:oMath" || node.name == "m:oMathPara" else { return nil }
        var att = ImageAttachment(data: Data(), width: 1, height: 1, name: node.name)
        att.sourceXML = omml
        WriterMath.measure(&att, node, xml: omml, size: size)
        return att
    }

    /// Insert the equation `omml` at the caret of `c`, selected, one undo step; its text in the size of the caret's text.
    /// A display equation (`m:oMathPara`) centres its paragraph, as Word's default justification does.
    @discardableResult
    static func insert(_ omml: String, into c: RichDocumentController) -> Bool {
        let at = c.document.clamped(c.selection.focus)
        let size = c.document.paragraphs[at.paragraph].style(at: at.offset).fontSize ?? 11
        guard let att = attachment(omml, size: size) else { return false }
        return c.insertInlineObject(att, alignment: att.name == "m:oMathPara" ? .center : nil)
    }

    /// Whether an equation put at the caret stands on a line of its own: the paragraph holds nothing else, or the
    /// selection it replaces is the whole of it. Word then writes `m:oMathPara`; in a line of text, a bare `m:oMath`.
    static func standsAlone(in c: RichDocumentController) -> Bool {
        let s = c.selection, a = c.document.clamped(s.anchor), f = c.document.clamped(s.focus)
        guard a.paragraph == f.paragraph else { return false }
        let p = c.document.paragraphs[f.paragraph]
        return p.text.isEmpty || (min(a.offset, f.offset) == 0 && max(a.offset, f.offset) == p.length)
    }

    /// Insert the equation typed in Word's linear format (`x^2`, `a/b`, `√(x)`, ...), built up as Word builds it.
    @discardableResult
    static func insertTyped(_ linear: String, into c: RichDocumentController) -> Bool {
        guard let omml = WordLinearMath.omml(linear, display: standsAlone(in: c)) else { return false }
        return insert(omml, into: c)
    }
}
