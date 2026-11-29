// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-CH-5: Review > Language > Set Proofing Language. The selected text is marked as one language (saved as the run's
// w:lang), and spelling checks it in that language; "Do not check spelling or grammar" (w:noProof) leaves it alone.
// OK is one undo step.

import Flutter
import FlutterSwiftBridge
import OfficeText

final class LanguageDialog: StatefulWidget {
    /// Word's proofing languages, by name, with their tags.
    static let languages: [(name: String, tag: String)] = [
        ("Arabic (Saudi Arabia)", "ar-SA"), ("Bengali (India)", "bn-IN"), ("Chinese (PRC)", "zh-CN"), ("Chinese (Taiwan)", "zh-TW"),
        ("Danish", "da-DK"), ("Dutch (Netherlands)", "nl-NL"), ("English (Australia)", "en-AU"), ("English (Canada)", "en-CA"),
        ("English (United Kingdom)", "en-GB"), ("English (United States)", "en-US"), ("Finnish", "fi-FI"), ("French (Canada)", "fr-CA"),
        ("French (France)", "fr-FR"), ("German (Germany)", "de-DE"), ("German (Switzerland)", "de-CH"), ("Greek", "el-GR"),
        ("Hebrew", "he-IL"), ("Hindi", "hi-IN"), ("Italian (Italy)", "it-IT"), ("Japanese", "ja-JP"), ("Korean", "ko-KR"),
        ("Norwegian (Bokmål)", "nb-NO"), ("Polish", "pl-PL"), ("Portuguese (Brazil)", "pt-BR"), ("Portuguese (Portugal)", "pt-PT"),
        ("Russian", "ru-RU"), ("Spanish (Mexico)", "es-MX"), ("Spanish (Spain)", "es-ES"), ("Swedish (Sweden)", "sv-SE"),
        ("Thai", "th-TH"), ("Turkish", "tr-TR"), ("Ukrainian", "uk-UA"),
    ]

    /// The list's box, in pixels.
    static let listHeight: Double = 220

    let language: String?
    let noProof: Bool
    let onOK: (_ language: String?, _ noProof: Bool) -> Void
    let onCancel: () -> Void

    init(language: String?, noProof: Bool, onOK: @escaping (String?, Bool) -> Void, onCancel: @escaping () -> Void) {
        self.language = language; self.noProof = noProof; self.onOK = onOK; self.onCancel = onCancel
        super.init()
    }
    override func createState() -> State<StatefulWidget> { LanguageDialogState() }

    /// The rows the list shows: Word's languages, and first the selection's own when it is not among them.
    static func rows(including tag: String?) -> [(name: String, tag: String)] {
        guard let tag, !tag.isEmpty, !languages.contains(where: { $0.tag.lowercased() == tag.lowercased() }) else { return languages }
        return [(tag, tag)] + languages
    }
}

final class LanguageDialogState: State<StatefulWidget> {
    private var _w: LanguageDialog { widget as! LanguageDialog }
    private var _rows: [(name: String, tag: String)] = []
    /// The picked row; nil keeps the text's language as it is.
    private(set) var picked: Int?
    private(set) var noProof = false
    let listScroll = ScrollController()

    override func initState() {
        super.initState()
        _rows = LanguageDialog.rows(including: _w.language)
        picked = _w.language.flatMap { t in _rows.firstIndex { $0.tag.lowercased() == t.lowercased() } }
        noProof = _w.noProof
    }

    /// Choose a row by its tag (a test's way in, as a click is).
    func pick(_ tag: String) { setState { self.picked = self._rows.firstIndex { $0.tag == tag } } }
    func setNoProof(_ on: Bool) { setState { self.noProof = on } }
    func ok() { _w.onOK(picked.map { _rows[$0].tag } ?? _w.language, noProof) }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        var rows: [Widget] = []
        for (i, row) in _rows.enumerated() {
            let on = i == picked
            rows.append(GestureDetector(onTap: { [weak self] in self?.setState { self?.picked = i } }, child:
                ColoredBox(color: on ? Color(0xFFCCE4F7) : Color(0x00000000), child:
                    Chrome.touchSized(fluent, alignment: Alignment.centerLeft, Padding(padding: EdgeInsets(left: 8, top: 4, right: 8, bottom: 4), child:
                        Text(row.name, style: fluent.typography.body))))))
        }
        let page: Widget = Column(crossAxisAlignment: .start, children: [
            Text("Mark selected text as:", style: fluent.typography.body),
            SizedBox(width: nil, height: 6),
            SizedBox(width: nil, height: LanguageDialog.listHeight, child: DecoratedBox(decoration: BoxDecoration(
                border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1)), child:
                Padding(padding: EdgeInsets(left: 1, top: 1, right: 1, bottom: 1), child:
                    SingleChildScrollView(controller: listScroll, child: Column(crossAxisAlignment: .stretch, children: rows))))),
            SizedBox(width: nil, height: 6),
            Text("The speller and other proofing tools automatically use dictionaries of the selected language, if available.",
                 style: fluent.typography.caption, softWrap: true),
            SizedBox(width: nil, height: 8),
            Checkbox(checked: noProof, onChanged: { [weak self] v in self?.setNoProof(v ?? false) },
                     content: Text("Do not check spelling or grammar", style: fluent.typography.body)),
        ])
        return DialogShell(title: "Language", page: page, okEnabled: true, width: 340,
                           onOK: { [weak self] in self?.ok() },
                           onCancel: { [weak self] in self?._w.onCancel() })
    }
}
