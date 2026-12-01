// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The title row (quick-access toolbar, document name, search) and the
// status bar (page, words, view switcher, zoom slider) — Word's top and
// bottom edges.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

/// The title row, fitted to the width it is given: a window that shares the
/// iPad's screen (Split View, Slide Over, a Stage Manager window) is a third
/// as wide as the row's fixed pieces, so the search box, then the app's name and
/// the AutoSave button, give way in turn rather than crushing the file name.
final class TitleRow: StatefulWidget {
    let session: OfficeSession
    let searchController: TextEditingController
    let onSearch: (String) -> Void

    init(session: OfficeSession, searchController: TextEditingController,
         onSearch: @escaping (String) -> Void) {
        self.session = session
        self.searchController = searchController
        self.onSearch = onSearch
        super.init()
    }

    override func createState() -> State<StatefulWidget> { TitleRowState() }
}

final class TitleRowState: State<StatefulWidget> {
    private var _width = Double.infinity
    private var _w: TitleRow { widget as! TitleRow }

    override func build(_ context: any BuildContext) -> Widget {
        SizeReporter(onSize: { [weak self] size in
            guard let self, self.mounted, abs(size.width - self._width) > 0.5 else { return }
            self.setState { self._width = size.width }
        }, child: TitleRowBar(session: _w.session, searchController: _w.searchController,
                              onSearch: _w.onSearch, width: _width))
    }
}

final class TitleRowBar: StatelessWidget {
    let session: OfficeSession
    let searchController: TextEditingController
    let onSearch: (String) -> Void
    let width: Double

    init(session: OfficeSession, searchController: TextEditingController,
         onSearch: @escaping (String) -> Void, width: Double) {
        self.session = session
        self.searchController = searchController
        self.onSearch = onSearch
        self.width = width
        super.init()
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let s = session.summary
        let c = session.controller
        let white = OfficeAppearance.white
        let name = session.title + (session.dirty ? " •" : "")
        let titleStyle = fluent.typography.bodyStrong?.copyWith(color: white)
        let captionStyle = fluent.typography.caption?.copyWith(color: white)
        func command(_ icon: IconData, _ tip: String, enabled: Bool = true,
                     action: @escaping () -> Void) -> Widget {
            FlatButton(child: Icon(icon, size: 17, color: white.withOpacity(enabled ? 1 : 0.4)),
                       tip: tip, enabled: enabled, width: 32, height: 32,
                       onAccent: true, action: action)
        }
        var leading: [Widget] = []
        if let host = session.hostName, session.onClose != nil {
            // A hosted document (a wiki page): the way back, first.
            leading = [
                FlatButton(child: Padding(padding: EdgeInsets(left: 6, top: 0, right: 10, bottom: 0),
                    child: Row(mainAxisSize: .min, children: [
                        Icon(FluentSystemIcons.back, size: 16, color: white), Chrome.gap(6),
                        Text(session.hostReturnLabel ?? "Back to \(host)", style: captionStyle, softWrap: false),
                    ])),
                    tip: session.hostReturnLabel ?? "Back to the \(host)", width: nil, height: OfficeAppearance.rowHeight(32), onAccent: true,
                    action: { [session] in session.onClose?() }),
                Chrome.gap(12),
            ]
        }
        // What fits: all of it from about 700 pt; no search box under that; and under
        // 460 pt neither the app's name nor the AutoSave button.
        let roomy = width >= 700, snug = width >= 460
        return ColoredBox(color: OfficeAppearance.titleBar,
            child: Padding(padding: EdgeInsets(left: 16, top: 10, right: 16, bottom: 10), child: Row(
                crossAxisAlignment: .center, children: leading + [
                    // The app's own icon (OfficeLogo.swift), where a lettered
                    // tile stood: "W", and "S" for Sheets and Slides alike.
                    SizedBox(width: 32, height: 32, child: CustomPaint(
                        painter: OfficeLogoPainter(kind: session.kind), child: SizedBox(expand: ()))),
                    Chrome.gap(10),
                ] + (snug ? [
                    Text(session.kind.appName, style: titleStyle),
                    Chrome.gap(24),
                ] : []) + [
                    command(FluentSystemIcons.save, "Save (⌘S)".keys) { [session] in session.onSave?() },
                    command(FluentSystemIcons.undo, "Undo (⌘Z)".keys, enabled: s.canUndo) { [session] in
                        if let undo = session.onUndo { undo() } else { c.undo() }
                    },
                    command(FluentSystemIcons.redo, "Redo (⇧⌘Z)".keys, enabled: s.canRedo) { [session] in
                        if let redo = session.onRedo { redo() } else { c.redo() }
                    },
                    Expanded(child: Padding(padding: EdgeInsets(left: 16, top: 0, right: 16, bottom: 0),
                        child: Center(child: Text(name, style: titleStyle, softWrap: false, overflow: .ellipsis)))),
                ] + (snug ? [
                    FlatButton(child: Padding(padding: EdgeInsets(left: 9, top: 0, right: 9, bottom: 0),
                        child: Text(session.autoSave ? "AutoSave on" : "AutoSave off", style: captionStyle)),
                        tip: "Toggle automatic recovery copies", checked: session.autoSave,
                        width: nil, height: OfficeAppearance.rowHeight(30), onAccent: true,
                        action: { [session] in session.onToggleAutoSave?() }),
                ] : []) + (roomy ? [
                    Chrome.gap(16),
                    SizedBox(width: 230 * SystemDisplay.current.chromeTextScale, height: OfficeAppearance.rowHeight(32), child: FluentTextBox(
                        controller: searchController,
                        placeholderText: session.kind == .document ? "Find in document (⌘F)".keys : session.kind == .workbook ? "Find in workbook (⌘F)".keys : "Find in presentation (⌘F)".keys,
                        onSubmitted: { [onSearch] q in onSearch(q) })),
                ] : []))))
    }
}

/// Marks an app's own status bar (Sheets, Slides), so the touch tests find every status bar however it is built.
final class StatusBarArea: StatelessWidget {
    let child: Widget
    init(child: Widget) { self.child = child; super.init() }
    override func build(_ context: any BuildContext) -> Widget { child }
}

final class StatusBar: StatelessWidget {
    let session: OfficeSession
    let message: String?

    init(session: OfficeSession, message: String?) {
        self.session = session
        self.message = message
        super.init()
    }

    override func build(_ context: any BuildContext) -> Widget {
        KeyboardRegion(name: "status", child: _body(context))
    }

    private func _body(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        let s = session.summary
        let caption = fluent.typography.caption?.copyWith(color: OfficeAppearance.ink(fluent))
        let dim = caption?.copyWith(color: OfficeAppearance.secondary(fluent))
        var left: [Widget] = [
            Text("Page \(session.pageInfo.page) of \(session.pageInfo.count == 0 ? "…" : String(session.pageInfo.count))", style: caption),
            Chrome.gap(20),
            Text(s.words == 1 ? "1 word" : "\(s.words) words", style: caption),
            Chrome.gap(20),
            Text("English (United States)", style: dim),
        ]
        if let message {
            left.append(Chrome.gap(20))
            left.append(Text(message, style: dim))
        }
        if session.agentOn {
            left.append(Chrome.gap(20))
            left.append(Text(session.agentClients == 0 ? "Agent: listening"
                             : session.agentClients == 1 ? "Agent connected" : "\(session.agentClients) agents connected",
                             style: session.agentClients == 0 ? dim : caption?.copyWith(color: fluent.accentColor.defaultBrushFor(fluent.brightness))))
        }
        var agent: [Widget] = []
        if let toggle = session.onToggleAgent {
            agent = [Chrome.toggle(FluentSystemIcons.link, session.agentOn ? "Stop letting an agent control this window" : "Let an agent control this window", session.agentOn, fluent, action: toggle),
                     Chrome.gap(12)]
        }
        let right: [Widget] = agent + [
            Chrome.toggle(FluentSystemIcons.onePage, "Print Layout", session.viewMode == .printLayout, fluent) { [session] in session.onViewMode?(.printLayout) },
            Chrome.toggle(FluentSystemIcons.document, "Web Layout", session.viewMode == .webLayout, fluent) { [session] in session.onViewMode?(.webLayout) },
            Chrome.toggle(FluentSystemIcons.readMode, "Read Mode", session.viewMode == .readMode, fluent) { [session] in session.onViewMode?(.readMode) },
            Chrome.gap(12),
            Chrome.icon(FluentSystemIcons.zoomOut, "Zoom Out", fluent) { [session] in session.onZoom?(session.zoom - 0.1) },
            SizedBox(width: 140, height: nil, child: Slider(
                value: session.zoom * 100,
                onChanged: { [session] v in session.onZoom?((v / 100 * 10).rounded() / 10) },
                min: 50, max: 300, label: "Zoom")),
            Chrome.icon(FluentSystemIcons.zoomIn, "Zoom In", fluent) { [session] in session.onZoom?(session.zoom + 0.1) },
            SizedBox(width: 44, height: nil, child: Text("\(Int((session.zoom * 100).rounded()))%", style: caption)),
        ]
        return DecoratedBox(
            decoration: BoxDecoration(
                color: OfficeAppearance.surface(fluent),
                border: Border(top: BorderSide(color: OfficeAppearance.border(fluent), width: 1))),
            child: Padding(padding: EdgeInsets(left: 18, top: 5, right: 12, bottom: 5), child: Row(
                crossAxisAlignment: .center,
                children: left + [Expanded(child: SizedBox(width: 0, height: 0, child: nil))] + right)))
    }
}
