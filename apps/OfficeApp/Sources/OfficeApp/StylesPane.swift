// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// W-ST-1: Word's Styles pane — every style in the document, the caret's
// one highlighted. A click applies it; the pencil opens Modify; the bin
// deletes a style you made (Normal and the headings stay). Character
// styles (W-ST-2) follow, marked "a"; a click puts one on the selection.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

private final class SPKeyed: StatelessWidget {
    let child: Widget
    init(_ id: String, _ child: Widget) { self.child = child; super.init(key: ValueKey(id)) }
    override func build(_ context: any BuildContext) -> Widget { child }
}

final class StylesPane: StatelessWidget {
    static let width = 272.0

    let session: OfficeSession
    let onModify: (String) -> Void
    let onClose: () -> Void

    init(session: OfficeSession, onModify: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        self.session = session; self.onModify = onModify; self.onClose = onClose
        super.init()
    }

    /// Normal and the headings cannot be deleted.
    static func deletable(_ id: String) -> Bool { id != RichNamedStyle.normalId && !id.hasPrefix("Heading") }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let c = session.controller
        let styles = c.document.styles.styles
        let current = c.currentNamedStyleId
        let header = Padding(padding: EdgeInsets(left: 18, top: 16, right: 8, bottom: 14), child: Row(
            crossAxisAlignment: .center, children: [
                Expanded(child: Text("Styles", style: fluent.typography.bodyStrong)),
                Chrome.icon(FluentSystemIcons.close, "Close", fluent, action: onClose),
            ]))
        // W-ST-2: the character styles follow the paragraph ones, each marked "a" as Word marks them (¶ for a paragraph style).
        let chars = c.document.characterStyles
        let currentChar = c.currentCharacterStyleId
        let kept = c.document.keptCharacterStyles
        let count = styles.count + chars.count
        let listKey = styles.map(\.id).joined(separator: ",") + "|" + chars.map { "\($0.id)=\($0.name)" }.joined(separator: ",")
            + "-\(current)-\(currentChar ?? "")"
        let mark = fluent.typography.caption?.copyWith(color: fluent.resources.textFillColorSecondary)
        let body = ListView(key: ValueKey(listKey), itemCount: count) { [session, onModify] _, i in
            if i >= styles.count {
                let entry = chars[i - styles.count]
                let on = entry.id == currentChar
                var row: [Widget] = [
                    Expanded(child: SPKeyed("sp-char-\(entry.id)", FlyoutListTile(
                        onPressed: { session.controller.applyCharacterStyle(on ? nil : entry.id) },
                        text: Text(entry.name, style: on ? fluent.typography.bodyStrong : fluent.typography.body, softWrap: false),
                        trailing: Text("a", style: mark),
                        margin: EdgeInsets(left: 0, top: 0, right: 0, bottom: 1),
                        selected: on))),
                    SPKeyed("sp-modify-\(entry.id)", Chrome.icon(FluentSystemIcons.edit, "Modify \(entry.name)", fluent, action: { onModify(entry.id) })),
                ]
                // A style the file brought stays (Word deletes only the user's own).
                if kept[entry.id] == nil {
                    row.append(SPKeyed("sp-delete-\(entry.id)", Chrome.icon(FluentSystemIcons.delete, "Delete \(entry.name)", fluent, action: {
                        session.controller.deleteCharacterStyle(entry.id)
                    })))
                }
                return Padding(padding: EdgeInsets(left: 8, top: 0, right: 8, bottom: 0),
                               child: Row(crossAxisAlignment: .center, children: row))
            }
            let entry = styles[i]
            var row: [Widget] = [
                Expanded(child: SPKeyed("sp-style-\(entry.id)", FlyoutListTile(
                    onPressed: { session.controller.setNamedStyle(entry.id) },
                    text: Text(entry.name, style: entry.id == current ? fluent.typography.bodyStrong : fluent.typography.body,
                               softWrap: false),
                    trailing: Text("\u{00B6}", style: mark),
                    margin: EdgeInsets(left: 0, top: 0, right: 0, bottom: 1),
                    selected: entry.id == current))),
                SPKeyed("sp-modify-\(entry.id)", Chrome.icon(FluentSystemIcons.edit, "Modify \(entry.name)", fluent, action: { onModify(entry.id) })),
            ]
            if Self.deletable(entry.id) {
                row.append(SPKeyed("sp-delete-\(entry.id)", Chrome.icon(FluentSystemIcons.delete, "Delete \(entry.name)", fluent, action: {
                    session.controller.deleteStyle(entry.id)
                })))
            }
            return Padding(padding: EdgeInsets(left: 8, top: 0, right: 8, bottom: 0),
                           child: Row(crossAxisAlignment: .center, children: row))
        }
        let footer = Padding(padding: EdgeInsets(left: 12, top: 8, right: 12, bottom: 12), child: Row(children: [
            SPKeyed("sp-new", Button(onPressed: { [session] in session.onNewStyleDialog?() }, child: Text("New Style\u{2026}"))),
        ]))
        return SizedBox(width: Self.width, height: nil, child: DecoratedBox(
            decoration: BoxDecoration(
                color: OfficeAppearance.surface(fluent),
                border: Border(left: BorderSide(color: OfficeAppearance.border(fluent), width: 1))),
            child: Column(crossAxisAlignment: .stretch, children: [header, Expanded(child: body), footer])))
    }
}
