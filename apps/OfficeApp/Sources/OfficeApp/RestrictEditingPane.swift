// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-RV-3: Word's Restrict Editing pane (Review > Restrict Editing), docked on the right. Pick the kind of editing
// people may still do, Start Enforcing with an optional password (stored as Word stores it, a salted SHA-512 hash of
// the password's legacy key), and Stop Protection, which asks for that password.

import Flutter
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation
import OfficeText

extension WordProtection {
    /// Restrict Editing's kinds, in the order Word's list has them: the label and the `w:edit` value.
    static let kinds: [(label: String, edit: String)] = [
        ("Tracked changes", "trackedChanges"), ("Comments", "comments"),
        ("No changes (Read only)", "readOnly"), ("Filling in forms", "forms"),
    ]

    /// Start Enforcing: nil when it took, else what to tell the user.
    @discardableResult
    static func start(_ c: RichDocumentController, kind: String, password: String, again: String) -> String? {
        guard password == again else { return "The passwords do not match." }
        c.setDocumentProtection(element(kind: kind, password: password))
        return nil
    }

    /// Stop Protection: nil when it took, else what to tell the user.
    @discardableResult
    static func stop(_ c: RichDocumentController, password: String) -> String? {
        guard let e = c.document.documentProtection else { return nil }
        guard accepts(e, password) else { return "The password is incorrect." }
        c.setDocumentProtection(nil)
        return nil
    }
}

final class RestrictEditingPane: StatefulWidget {
    let controller: RichDocumentController
    let onClose: () -> Void

    init(controller: RichDocumentController, onClose: @escaping () -> Void) {
        self.controller = controller
        self.onClose = onClose
        super.init()
    }

    override func createState() -> State<StatefulWidget> { RestrictEditingPaneState() }
}

final class RestrictEditingPaneState: State<StatefulWidget> {
    private var _w: RestrictEditingPane { widget as! RestrictEditingPane }
    private var c: RichDocumentController { _w.controller }
    /// "Allow only this type of editing in the document", and the kind picked.
    private var _limit = true
    private var _kind = "readOnly"
    /// Start Enforcing (or Stop Protection) is asking for the password.
    private var _asking = false
    private var _message = ""
    private let _password = TextEditingController()
    private let _again = TextEditingController()

    override func initState() {
        super.initState()
        if let e = c.document.documentProtection, let k = RichDocument.protectionAttribute(e, "w:edit"),
           WordProtection.kinds.contains(where: { $0.edit == k }) { _kind = k }
    }

    private func _reset() { _asking = false; _message = ""; _password.text = ""; _again.text = "" }

    func startEnforcing() {
        if let m = WordProtection.start(c, kind: _kind, password: _password.text, again: _again.text) {
            setState { _message = m }
        } else {
            setState { _reset() }
        }
    }

    func stopProtection() {
        if let e = c.document.documentProtection, WordProtection.hasPassword(e), !_asking {
            setState { _asking = true; _message = "" }
            return
        }
        if let m = WordProtection.stop(c, password: _password.text) {
            setState { _message = m; _password.text = "" }
        } else {
            setState { _reset() }
        }
    }

    private func _field(_ id: String, _ t: TextEditingController, submit: @escaping () -> Void) -> Widget {
        SizedBox(width: nil, height: Chrome.fieldHeight, child: FluentTextBox(
            key: ValueKey(id), controller: t, placeholderText: "", onSubmitted: { _ in submit() }, obscureText: true))
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let ink = fluent.resources.textFillColorPrimary
        let gap: (Double) -> Widget = { SizedBox(width: nil, height: $0, child: nil) }
        return AnimatedBuilder(animation: c, builder: { [weak self] _, _ in
            guard let self else { return SizedBox(width: 0, height: 0, child: nil) }
            let enforced = self.c.document.protectionKind != nil
            var rows: [Widget] = []
            if enforced {
                let kind = self.c.document.protectionKind ?? ""
                let what = switch kind {
                case "forms": "You may only fill in the forms in this document."
                case "comments": "You may only insert comments in this document."
                case "trackedChanges": "You may edit this document, but all changes will be tracked."
                default: "This document is protected from unintentional editing. You may read it, but not change it."
                }
                rows += [Text("Your permissions", style: fluent.typography.bodyStrong), gap(4),
                         Text(what, style: fluent.typography.body), gap(12)]
                if self._asking {
                    rows += [Text("Password", style: fluent.typography.caption), gap(4),
                             self._field("restrict.stopPassword", self._password) { [weak self] in self?.stopProtection() }, gap(8),
                             Row(children: [
                                 Padding(key: ValueKey("restrict.stopOK"), padding: EdgeInsets(left: 0, top: 0, right: 6, bottom: 0),
                                         child: Button(onPressed: { [weak self] in self?.stopProtection() }, child: Text("OK"))),
                                 Padding(key: ValueKey("restrict.stopCancel"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                                         child: Button(onPressed: { [weak self] in self?.setState { self?._reset() } }, child: Text("Cancel"))),
                             ])]
                } else {
                    rows.append(Padding(key: ValueKey("restrict.stop"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                                        child: Button(onPressed: { [weak self] in self?.stopProtection() }, child: Text("Stop Protection"))))
                }
            } else {
                rows += [Text("Editing restrictions", style: fluent.typography.bodyStrong), gap(4),
                         Checkbox(key: ValueKey("restrict.limit"), checked: self._limit,
                                  onChanged: { [weak self] v in self?.setState { self?._limit = v ?? false } },
                                  content: Text("Allow only this type of editing in the document:")), gap(6),
                         ComboBox<String>(
                             key: ValueKey("restrict.kind"),
                             value: self._kind,
                             items: WordProtection.kinds.map { ComboBoxItem<String>(value: $0.edit, child: Text($0.label, style: fluent.typography.body)) },
                             onChanged: self._limit ? { [weak self] v in if let v { self?.setState { self?._kind = v } } } : nil),
                         gap(14), Text("Start enforcement", style: fluent.typography.bodyStrong), gap(4)]
                if self._asking {
                    rows += [Text("Enter new password (optional):", style: fluent.typography.caption), gap(4),
                             self._field("restrict.password", self._password) { [weak self] in self?.startEnforcing() }, gap(6),
                             Text("Reenter password to confirm:", style: fluent.typography.caption), gap(4),
                             self._field("restrict.again", self._again) { [weak self] in self?.startEnforcing() }, gap(8),
                             Row(children: [
                                 Padding(key: ValueKey("restrict.startOK"), padding: EdgeInsets(left: 0, top: 0, right: 6, bottom: 0),
                                         child: Button(onPressed: { [weak self] in self?.startEnforcing() }, child: Text("OK"))),
                                 Padding(key: ValueKey("restrict.startCancel"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                                         child: Button(onPressed: { [weak self] in self?.setState { self?._reset() } }, child: Text("Cancel"))),
                             ])]
                } else {
                    rows.append(Padding(key: ValueKey("restrict.start"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                                        child: Button(onPressed: self._limit ? { [weak self] in self?.setState { self?._asking = true; self?._message = "" } } : nil,
                                                      child: Text("Yes, Start Enforcing Protection"))))
                }
            }
            if !self._message.isEmpty {
                rows += [gap(6), Text(self._message, style: fluent.typography.caption?.copyWith(color: Color(0xFFC42B1C)))]
            }
            let header = Row(children: [
                Expanded(child: Text("Restrict Editing", style: fluent.typography.bodyStrong)),
                Padding(key: ValueKey("restrict.close"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                        child: IconButton(icon: Icon(FluentSystemIcons.close, size: 14, color: ink), onPressed: self._w.onClose)),
            ])
            return SizedBox(width: 300, height: nil, child: DecoratedBox(
                decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                          border: Border(left: BorderSide(color: fluent.resources.controlStrokeColorDefault, width: 1))),
                child: Padding(padding: EdgeInsets(left: 12, top: 12, right: 12, bottom: 12), child: Column(
                    crossAxisAlignment: .stretch, children: [
                        header, gap(12),
                        Expanded(child: SingleChildScrollView(child: Column(crossAxisAlignment: .stretch, children: rows))),
                    ]))))
        })
    }
}
