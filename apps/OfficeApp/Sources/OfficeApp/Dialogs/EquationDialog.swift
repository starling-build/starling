// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-OB-5: Insert > Equation > Insert New Equation in Word. The equation is typed in Word's linear format (x^2, a/b,
// √(x), ∑_(i=1)^n i ...) and built up as Word builds it (WordLinearMath) when OK is pressed, or picked from Word's
// built-in equations (Area of Circle ... Trig Identity 2), which go in at once.

import Flutter
import FlutterSwiftBridge
import OfficeText

final class EquationDialog: StatefulWidget {
    let onOK: (String) -> Void
    let onCancel: () -> Void
    init(onOK: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onOK = onOK; self.onCancel = onCancel
        super.init()
    }
    override func createState() -> State<StatefulWidget> { EquationDialogState() }
}

final class EquationDialogState: State<StatefulWidget> {
    private var _w: EquationDialog { widget as! EquationDialog }
    private let _text = TextEditingController()
    /// Pieces of the linear format, put at the end of the box when pressed.
    static let pieces: [(String, String)] = [
        ("Fraction  a/b", "/"), ("Superscript  x^2", "^"), ("Subscript  x_1", "_"), ("Square root  √(x)", "√("),
        ("Sum  ∑_(i=1)^n", "∑_"), ("Integral  ∫_0^1", "∫_"), ("Matrix  [■(a&b@c&d)]", "[■("), ("π", "π"), ("±", "±"),
        ("∞", "∞"), ("→", "→"), ("≤", "≤"), ("≥", "≥"), ("≠", "≠"), ("×", "×"), ("÷", "÷"),
    ]

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let pieces: [Widget] = Self.pieces.enumerated().map { k, p in
            PKeyed("eq-piece-\(k)", Chrome.textToggle(p.0, false, fluent,
                                                      action: { [weak self] in self?.setState { self?._text.text += p.1 } }))
        }
        // Word's built-in equations: one press inserts it, as Word's gallery does.
        let builtIn: [Widget] = WordLinearMath.gallery.enumerated().map { k, g in
            PKeyed("eq-gallery-\(k)", Chrome.textToggle(g.name, false, fluent, action: { [weak self] in self?._w.onOK(g.linear) }))
        }
        let ok = WordLinearMath.omml(_text.text, display: false) != nil
        return DialogShell(title: "Equation", page: Column(crossAxisAlignment: .start, children: [
            Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 6), child: Text("Type the equation (linear format)")),
            PKeyed("eq-text", SizedBox(width: 380, height: Chrome.fieldHeight, child: FluentTextBox(
                controller: _text, onChanged: { [weak self] _ in self?.setState {} },
                onSubmitted: { [weak self] t in if WordLinearMath.omml(t, display: false) != nil { self?._w.onOK(t) } },
                autofocus: true))),
            Padding(padding: EdgeInsets(left: 0, top: 10, right: 0, bottom: 4), child: Text("Insert")),
            Wrap(spacing: 4, runSpacing: 2, children: pieces),
            Padding(padding: EdgeInsets(left: 0, top: 10, right: 0, bottom: 4), child: Text("Built-in")),
            Wrap(spacing: 4, runSpacing: 2, children: builtIn),
        ]), width: 420,
        onOK: { [weak self] in
            guard let self, ok else { return }
            self._w.onOK(self._text.text)
        },
        onCancel: { [weak self] in self?._w.onCancel() })
    }
}
