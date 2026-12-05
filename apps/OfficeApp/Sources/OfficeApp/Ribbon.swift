// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The ribbon: Word's tab strip (File, Home, Insert, Draw, Layout,
// References, Review, View) over one row of groups per tab. File is not a
// tab but the door to Backstage. The Home tab is complete; Insert, Layout
// and View carry what the document model supports today; Draw, References
// and Review are placeholders that keep the strip Word-shaped.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import CupertinoIcons
import Foundation

enum RibbonTab: Int, CaseIterable {
    case home, insert, layout, references, review, view
    /// Contextual: shown while a picture is selected or the caret is in a
    /// table, as Word does.
    case pictureFormat, shapeFormat, tableLayout, tableDesign
    /// Word only; contextual while the header and footer are being edited.
    case headerFooter
    /// Slides only; contextual while a chart is selected.
    case chartDesign
    /// Slides only; shown while Slide Master view is open.
    case slideMaster
    /// Slides only.
    case design, transitions, slideShow, animations, draw
    /// Sheets only.
    case formulas, data
    /// Slides only; contextual while a SmartArt graphic is selected.
    case smartArtDesign
    /// Sheets only; contextual while a slicer is selected.
    case slicer
    /// Sheets only; contextual while the active cell is in a PivotTable.
    case pivotAnalyze
    /// Sheets only; contextual while the active cell is in a pivot table.
    case pivotDesign
    case sparkline
    /// Slides only; contextual while a sound or video is selected.
    case playback

    /// The tabs a kind shows, in strip order (contextual ones aside).
    static func strip(for kind: DocumentKind) -> [RibbonTab] {
        switch kind {
        case .document: return [.home, .insert, .draw, .design, .layout, .references, .review, .view]
        case .presentation: return [.home, .insert, .draw, .design, .transitions, .animations, .slideShow, .review, .view]
        case .workbook: return [.home, .insert, .draw, .layout, .formulas, .data, .review, .view]
        }
    }

    var title: String {
        switch self {
        case .home: return "Home"
        case .insert: return "Insert"
        case .layout: return "Layout"
        case .references: return "References"
        case .review: return "Review"
        case .view: return "View"
        case .pictureFormat: return "Picture Format"
        case .shapeFormat: return "Shape Format"
        case .tableLayout: return "Table Layout"
        case .tableDesign: return "Table Design"
        case .headerFooter: return "Header & Footer"
        case .chartDesign: return "Chart Design"
        case .slideMaster: return "Slide Master"
        case .design: return "Design"
        case .transitions: return "Transitions"
        case .slideShow: return "Slide Show"
        case .animations: return "Animations"
        case .draw: return "Draw"
        case .formulas: return "Formulas"
        case .data: return "Data"
        case .smartArtDesign: return "SmartArt Design"
        case .slicer: return "Slicer"
        case .pivotAnalyze: return "PivotTable Analyze"
        case .pivotDesign: return "PivotTable Design"
        case .sparkline: return "Sparkline"
        case .playback: return "Playback"
        }
    }

    var isContextual: Bool { self == .pictureFormat || self == .shapeFormat || self == .tableLayout || self == .tableDesign || self == .chartDesign || self == .smartArtDesign || self == .slideMaster || self == .headerFooter || self == .slicer || self == .pivotAnalyze || self == .pivotDesign || self == .sparkline || self == .playback }
}

final class Ribbon: StatelessWidget {
    let session: OfficeSession
    let tab: RibbonTab
    let collapsed: Bool
    let onTab: (RibbonTab) -> Void
    let onCollapse: () -> Void

    init(session: OfficeSession, tab: RibbonTab, collapsed: Bool,
         onTab: @escaping (RibbonTab) -> Void, onCollapse: @escaping () -> Void) {
        self.session = session
        self.tab = tab
        self.collapsed = collapsed
        self.onTab = onTab
        self.onCollapse = onCollapse
        super.init()
    }

    override func build(_ context: any BuildContext) -> Widget {
        KeyboardRegion(name: "ribbon", child: KeyTipLayer(child: _body(context)))
    }

    private func _body(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        var children: [Widget] = [_strip(fluent)]
        if !collapsed {
            children.append(SizedBox(
                width: nil, height: Chrome.ribbonHeight,
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: OfficeAppearance.surface(fluent),
                        border: Border(bottom: BorderSide(color: OfficeAppearance.border(fluent), width: 1))),
                    child: Row(crossAxisAlignment: .stretch, children: [
                        Expanded(child: RibbonFit(key: ValueKey("\(session.kind)/\(tab)"), groups: _groups(fluent))),
                        _collapseButton(fluent),
                    ]))))
        }
        return Column(crossAxisAlignment: .stretch, children: children)
    }

    // MARK: Tab strip

    private func _strip(_ fluent: FluentThemeData) -> Widget {
        var items: [Widget] = [_fileTab(fluent)]
        for t in RibbonTab.strip(for: session.kind) { items.append(_tab(t, fluent)) }
        let slidePicture = session.deck?.selection.contains { $0.picture != nil } ?? false
        if (session.summary.imageIndex != nil && session.imageTab != .tableLayout) || slidePicture { items.append(_tab(session.imageTab, fluent)) }
        if session.deck?.selectionHasShape ?? false { items.append(_tab(.shapeFormat, fluent)) }
        // (One Table Design tab: in Slides the chosen table and the caret in its cell both ask for it.)
        let slideTable = session.deck?.selectedTableOptions != nil
        if slideTable || session.summary.inCell { items.append(_tab(.tableDesign, fluent)) }
        if session.summary.inCell { items.append(_tab(.tableLayout, fluent)) }
        if session.deck?.selectedChart != nil || session.wordChart != nil { items.append(_tab(.chartDesign, fluent)) }
        if session.deck?.selectedSmartArt != nil || session.wordSmartArt != nil { items.append(_tab(.smartArtDesign, fluent)) }
        if session.deck?.selectedPlayback != nil { items.append(_tab(.playback, fluent)) }
        if session.workbook?.selectedSlicer != nil { items.append(_tab(.slicer, fluent)) }
        if let wb = session.workbook, wb.pivotIndex(at: wb.active) != nil { items.append(_tab(.pivotAnalyze, fluent)) }
        if session.workbook?.activePivot != nil { items.append(_tab(.pivotDesign, fluent)) }
        if let wb = session.workbook, wb.sparklineAt(wb.active) != nil { items.append(_tab(.sparkline, fluent)) }
        if session.workbook?.shapeFormatSelected ?? false { items.append(_tab(.shapeFormat, fluent)) }
        if session.workbook?.selectedChartIndex != nil { items.append(_tab(.chartDesign, fluent)) }
        if session.headerFooterOpen, session.kind == .document { items.append(_tab(.headerFooter, fluent)) }
        if session.deck?.inMasterView ?? false { items.insert(_tab(.slideMaster, fluent), at: 1) }
        return ColoredBox(color: OfficeAppearance.surface(fluent),
            // Touch-first: the tabs themselves are a finger tall under the strip's top inset.
            child: SizedBox(width: nil, height: OfficeAppearance.rowHeight(44) + (fluent.isTouch ? 5 : 0), child: SingleChildScrollView(scrollDirection: .horizontal,
                child: Padding(padding: EdgeInsets(left: 12, top: 5, right: 12, bottom: 0),
                    child: Row(crossAxisAlignment: .end, children: items)))))
    }

    /// File is a quiet pill in the chrome's own fill, bold like a selected
    /// tab — deliberately not a saturated brand block.
    private func _fileTab(_ fluent: FluentThemeData) -> Widget {
        let accent = fluent.accentColor.defaultBrushFor(fluent.brightness)
        let open = { [session] in session.unsavedPrompt = nil; session.onBackstage?(true) }
        return Semantics(label: "File", button: true, onTap: open, excludeSemantics: true, child: HoverButton(
            builder: { _, states in
                Padding(padding: EdgeInsets(left: 0, top: 0, right: 6, bottom: 4), child: DecoratedBox(
                    decoration: BoxDecoration(color: accent.withOpacity(0.08),
                                              border: Border.all(color: states.contains(.focused) ? accent : OfficeAppearance.border(fluent),
                                                                 width: states.contains(.focused) ? 2 : 1),
                                              borderRadius: BorderRadius.all(Radius(circular: 4))),
                    child: Padding(padding: EdgeInsets(left: 14, top: 5, right: 14, bottom: 5),
                                   child: Text("File", style: fluent.typography.bodyStrong?.copyWith(color: accent)))))
            },
            onPressed: open,
            semanticLabel: "File"))
    }

    private func _tab(_ t: RibbonTab, _ fluent: FluentThemeData) -> Widget {
        let selected = t == tab && !collapsed
        let accent = fluent.accentColor.defaultBrushFor(fluent.brightness)
        let underline = selected ? accent : Color(0x00000000)
        let open = { [onTab, onCollapse, collapsed] in
            if collapsed { onCollapse() }
            onTab(t)
        }
        // A reader hears "Home, tab, selected" rather than plain text: the button inside makes no node.
        return Semantics(label: t.title, role: .tab, selected: selected, onTap: open, excludeSemantics: true,
                         child: HoverButton(
            builder: { _, states in
                let ring = states.contains(.focused)
                return Padding(padding: EdgeInsets(left: 2, top: 0, right: 2, bottom: 0), child: Column(
                    mainAxisAlignment: .end, crossAxisAlignment: .center, children: [
                        DecoratedBox(
                            decoration: BoxDecoration(border: Border.all(color: ring ? accent : Color(0x00000000), width: 2),
                                                      borderRadius: BorderRadius.all(Radius(circular: 4))),
                            child: Padding(padding: EdgeInsets(left: 10, top: 6, right: 10, bottom: 4),
                                           child: Text(t.title, style: selected
                                               ? fluent.typography.bodyStrong?.copyWith(color: accent)
                                               : fluent.typography.body?.copyWith(color: OfficeAppearance.secondary(fluent))))),
                        SizedBox(width: 36, height: 3, child: DecoratedBox(decoration: BoxDecoration(
                            color: underline, borderRadius: BorderRadius.all(Radius(circular: 2))))),
                    ]))
            },
            onPressed: open,
            semanticLabel: t.title))
    }

    private func _collapseButton(_ fluent: FluentThemeData) -> Widget {
        Padding(padding: EdgeInsets(left: 4, top: 4, right: 8, bottom: 4), child: Column(
            mainAxisAlignment: .end, children: [
                Chrome.icon(FluentSystemIcons.chevronUp, "Collapse the ribbon", fluent, action: onCollapse),
            ]))
    }

    // MARK: Groups per tab

    private func _groups(_ fluent: FluentThemeData) -> [Widget] {
        if session.kind == .presentation, let groups = slidesGroups(fluent) { return groups }
        if session.kind == .workbook, let groups = sheetsGroups(fluent) { return groups }
        switch tab {
        case .home: return _home(fluent)
        case .insert: return _insert(fluent)
        case .layout: return _layout(fluent)
        case .design: return _design(fluent)
        case .view: return _view(fluent)
        case .pictureFormat: return _pictureFormat(fluent, shape: session.imageTab == .shapeFormat)
        case .shapeFormat: return _pictureFormat(fluent, shape: true)
        case .tableLayout: return _tableLayout(fluent)
        case .references: return _references(fluent)
        case .review: return _review(fluent)
        case .tableDesign: return session.summary.inCell ? _tableDesign(fluent) : []
        case .chartDesign:
            guard let (image, chart) = session.wordChart else { return [] }
            let c = session.controller
            return chartDesignGroups(chart, fluent, theme: WriterCharts.theme(image.id) ?? DeckTheme(),
                                     set: { WordChartEdit.set($0, of: image, in: c) },
                                     altText: { [session] in session.onPictureDialog?(.altText) },
                                     delete: { c.deleteForward() },
                                     styles: WordChartEdit.styles(of: image, chart: chart, in: c))
        case .headerFooter: return session.headerFooterOpen ? _headerFooter(fluent) : []
        case .smartArtDesign:
            guard let host = session.wordSmartArt else { return [] }
            return _smartArtDesign(host, fluent)
        case .draw: return session.kind == .document ? writerDrawGroups(fluent) : []
        case .transitions, .slideShow, .slideMaster, .animations, .formulas, .data, .slicer, .pivotAnalyze, .pivotDesign, .sparkline, .playback: return []
        }
    }

    // MARK: Design

    /// W-PG-3: Design > Page Background: Watermark, Page Color, Page Borders.
    func _design(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        let presets: [(String, () -> Void)] = WordWatermark.presets.map { p in
            (p, { [session] in
                var t = WordWatermark.TextMark(); t.text = p
                session.onWatermark?(.text(t))
            })
        }
        let watermark = Chrome.menu(Text("Watermark"), Icon(FluentSystemIcons.textT, size: Chrome.iconSize,
                                                             color: fluent.resources.textFillColorPrimary), fluent,
                                    presets + [("Custom Watermark…", { [session] in session.onWatermarkDialog?() }),
                                               ("Remove Watermark", { [session] in session.onWatermark?(WatermarkChoice.none) })],
                                    keyPrefix: "watermark")
        let pageColor = Chrome.colorMenu(FluentSystemIcons.paintBrush, "Page Color", fluent,
                                         colors: OfficeColors.highlight, none: "No Color", title: "Page Color") { [session] color in
            c.setPageColor(color.map { UInt32(truncatingIfNeeded: $0.value) & 0xFFFFFF })
            session.syncPageSetup()
        }
        func pick(_ change: WordDesign.Change) -> () -> Void { { [session] in session.onDesign?(change) } }
        func items<T>(_ list: [T], _ name: (T) -> String, _ change: @escaping (T) -> WordDesign.Change) -> [MenuFlyoutItemBase] {
            list.map { v in MenuFlyoutItem(text: Text(name(v)), onPressed: pick(change(v))) }
        }
        let doc = c.document
        let current = (theme: WordDesign.themeName(of: doc), colors: WordDesign.colors(of: doc).name,
                       fonts: WordDesign.fonts(of: doc).name, effects: WordDesign.effectsName(of: doc))
        func mark(_ name: String, _ now: String) -> String { name == now ? "\u{2713} " + name : name }
        let formatting = Chrome.group("Document Formatting", fluent, [
            Chrome.menuButton(FluentSystemIcons.document, "Themes", "Themes: change the document's colours, fonts and effects at once", fluent,
                              items: items(WordThemePreset.presets, { mark($0.name, current.theme) }, { .theme($0) })),
            Chrome.gap(),
            Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.paintBrush, "Colors", "Theme colours", fluent,
                                  items: items(WordColorSet.presets, { mark($0.name, current.colors) }, { .init(colors: $0) })),
                Chrome.vgap(2),
                Chrome.menuButton(FluentSystemIcons.textT, "Fonts", "Theme fonts", fluent,
                                  items: items(WordFontSet.presets, { mark($0.name, current.fonts) + " (" + $0.major + " / " + $0.minor + ")" }, { .init(fonts: $0) })),
            ]),
            Chrome.gap(),
            Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.lineSpacing, "Paragraph Spacing", "Spacing for the whole document", fluent,
                                  items: items([WordParagraphSpacing.normal] + WordParagraphSpacing.presets, { $0.name }, { .init(spacing: $0) })),
                Chrome.vgap(2),
                Chrome.menuButton(FluentSystemIcons.highlight, "Effects", "Theme effects for shapes", fluent,
                                  items: items(WordEffectSet.presets, { mark($0.name, current.effects) }, { .init(effects: $0) })),
                Chrome.vgap(2),
                Chrome.small(FluentSystemIcons.check, "Set as Default", fluent) { [session] in session.onDesignSetDefault?() },
            ]),
        ])
        return [formatting, Chrome.group("Page Background", fluent, [
            Chrome.rows([watermark, Chrome.vgap(2), pageColor]),
            Chrome.gap(),
            Chrome.big(FluentSystemIcons.onePage, "Page Borders", fluent) { [session] in session.onPageBordersDialog?() },
        ])]
    }

    // MARK: References

    /// W-FN-1: footnotes and endnotes. (The other References groups arrive with their own rows.)
    func _references(_ fluent: FluentThemeData) -> [Widget] {
        let automatic1 = ContentsOptions(), automatic2 = ContentsOptions()
        return [Chrome.group("Table of Contents", fluent, [
            Chrome.menuButton(FluentSystemIcons.textT, "Table of Contents", nil, fluent, items: [
                MenuFlyoutItem(text: Text("Automatic Table (dot leader)"), onPressed: { [session] in session.onInsertContents?(automatic1) }),
                MenuFlyoutItem(text: Text("Automatic Table (no leader)"), onPressed: { [session] in
                    var o = automatic2; o.tabLeader = nil; session.onInsertContents?(o) }),
                MenuFlyoutItem(text: Text("Custom Table of Contents…"), onPressed: { [session] in session.onContentsDialog?() }),
            ]),
            Chrome.menuButton(FluentSystemIcons.textT, "Update Table", nil, fluent, items: [
                MenuFlyoutItem(text: Text("Update page numbers only"), onPressed: { [session] in session.onUpdateContents?(true) }),
                MenuFlyoutItem(text: Text("Update entire table"), onPressed: { [session] in session.onUpdateContents?(false) }),
            ]),
        ]), Chrome.group("Footnotes", fluent, [
            Chrome.big(FluentSystemIcons.textT, "Insert Footnote", fluent) { [session] in session.onInsertNote?(.footnote) },
            Chrome.big(FluentSystemIcons.textT, "Insert Endnote", fluent) { [session] in session.onInsertNote?(.endnote) },
            Chrome.big(FluentSystemIcons.textT, "Edit Note", fluent) { [session] in session.onEditNote?() },
            Chrome.menuButton(FluentSystemIcons.textT, "Next Footnote", nil, fluent, items: [
                MenuFlyoutItem(text: Text("Next Footnote"), onPressed: { [session] in session.onNextNote?(.footnote) }),
                MenuFlyoutItem(text: Text("Next Endnote"), onPressed: { [session] in session.onNextNote?(.endnote) }),
            ]),
            Chrome.big(FluentSystemIcons.textT, "Footnote and Endnote…", fluent) { [session] in session.onNoteOptions?() },
        ]), Chrome.group("Captions", fluent, [
            Chrome.big(FluentSystemIcons.textT, "Insert Caption", fluent) { [session] in session.onCaptionDialog?() },
            Chrome.big(FluentSystemIcons.textT, "Insert Table of Figures", fluent) { [session] in session.onFiguresDialog?() },
            Chrome.big(FluentSystemIcons.link, "Cross-reference", fluent) { [session] in session.onCrossReferenceDialog?() },
        ])]
    }

    // MARK: Review

    /// Review > Comments for a deck, as PowerPoint 365's: New Comment (on the selected shape, else the slide),
    /// Delete (this slide's comments), Previous, Next, Show Comments.
    func _slideComments(_ deck: DeckController, _ fluent: FluentThemeData) -> Widget {
        let has = !deck.commentThreads(deck.current).isEmpty
        let any = has || deck.commentCount > 0
        return Chrome.group("Comments", fluent, [
            Chrome.big(FluentSystemIcons.comment, "New Comment", fluent) { [session] in session.onCommentsPane?(true) },
            Chrome.rows([
                Chrome.small(FluentSystemIcons.delete, "Delete", fluent, enabled: has) { deck.deleteSlideComments() },
                Chrome.small(FluentSystemIcons.chevronUp, "Previous", fluent, enabled: any) { deck.goToComment(forward: false) },
                Chrome.small(FluentSystemIcons.chevronDown, "Next", fluent, enabled: any) { deck.goToComment(forward: true) },
            ]),
            Chrome.bigToggle(FluentSystemIcons.comment, "Show Comments", session.commentsPaneOpen, fluent) { [session] in session.onCommentsPane?(false) },
        ])
    }

    /// Word's Review tab: Proofing (spelling, the word count; a deck counts every slide's text), and for a
    /// document Tracking (Track Changes, Show Markup) and Changes (Accept, Reject, Previous, Next).
    func _review(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        let proofing = Chrome.group("Proofing", fluent, [
            Chrome.bigToggle(FluentSystemIcons.textGrammarWand, "Spelling", session.checkSpelling, fluent) { [session] in session.onToggleSpelling?() },
            Chrome.big(FluentSystemIcons.textT, "Word Count", fluent) { [session] in
                if let deck = session.deck {
                    var words = 0, chars = 0, paragraphs = 0
                    for i in deck.slides.indices {
                        for stop in deck.textStops(i) where stop.shape != nil {
                            let d = stop.controller.document
                            words += d.wordCount; chars += d.characterCount; paragraphs += d.paragraphs.count
                        }
                    }
                    session.onStatus?("\(deck.slides.count) slide\(deck.slides.count == 1 ? "" : "s"): \(words) words, \(chars) characters, \(paragraphs) paragraphs")
                    return
                }
                let d = c.document
                session.onStatus?("\(d.wordCount) words, \(d.characterCount) characters, \(d.paragraphs.count) paragraphs")
            },
        ])
        if let deck = session.deck { return [proofing, _slideComments(deck, fluent)] }
        guard session.kind == .document else { return [proofing] }
        let markup = session.theme.markup
        func mode(_ m: RichTextTheme.Markup, _ name: String) -> MenuFlyoutItem {
            MenuFlyoutItem(text: Text(name), leading: Icon(markup == m ? FluentSystemIcons.check : FluentSystemIcons.textT, size: Chrome.iconSize,
                                                         color: markup == m ? fluent.resources.textFillColorPrimary : Color(0x00000000)),
                           onPressed: { [session] in session.onMarkup?(m) })
        }
        let markupName = switch markup { case .all: "All Markup"; case .simple: "Simple Markup"; case .none: "No Markup"; case .original: "Original" }
        let tracking = Chrome.group("Tracking", fluent, [
            Chrome.bigToggle(FluentSystemIcons.edit, "Track Changes", c.document.trackRevisions, fluent) { [session] in session.onToggleTrackChanges?() },
            Chrome.rows([Chrome.menuButton(FluentSystemIcons.document, markupName, "Display for Review", fluent, items: [
                mode(.simple, "Simple Markup"), mode(.all, "All Markup"), mode(.none, "No Markup"), mode(.original, "Original"),
            ])]),
        ])
        func said(_ n: Int, _ accept: Bool) {
            session.onStatus?(n == 0 ? "No tracked change here" : "\(n) change\(n == 1 ? "" : "s") \(accept ? "accepted" : "rejected")")
        }
        let changes = Chrome.group("Changes", fluent, [Chrome.rows([
            // A split button, as in Word: the button itself is Accept and Move to Next; the arrow holds the rest.
            Chrome.splitMenuButton(FluentSystemIcons.check, "Accept", "Accept this change and move to the next", menuTip: "Accept options", fluent,
                                   action: { said(c.resolveChanges(accept: true), true); c.selectAdjacentChange(forward: true) }, items: [
                MenuFlyoutItem(text: Text("Accept and Move to Next"), onPressed: { said(c.resolveChanges(accept: true), true); c.selectAdjacentChange(forward: true) }),
                MenuFlyoutItem(text: Text("Accept This Change"), onPressed: { said(c.resolveChanges(accept: true), true) }),
                MenuFlyoutItem(text: Text("Accept All Changes"), onPressed: { said(c.resolveAllChanges(accept: true), true) }),
                MenuFlyoutItem(text: Text("Accept All Changes and Stop Tracking"), onPressed: { [session] in
                    said(c.resolveAllChanges(accept: true), true)
                    if c.document.trackRevisions { session.onToggleTrackChanges?() }
                }),
            ]),
            // A split button, as in Word: the button itself is Reject and Move to Next; the arrow holds the rest.
            Chrome.splitMenuButton(FluentSystemIcons.close, "Reject", "Reject this change and move to the next", menuTip: "Reject options", fluent,
                                   action: { said(c.resolveChanges(accept: false), false); c.selectAdjacentChange(forward: true) }, items: [
                MenuFlyoutItem(text: Text("Reject and Move to Next"), onPressed: { said(c.resolveChanges(accept: false), false); c.selectAdjacentChange(forward: true) }),
                MenuFlyoutItem(text: Text("Reject This Change"), onPressed: { said(c.resolveChanges(accept: false), false) }),
                MenuFlyoutItem(text: Text("Reject All Changes"), onPressed: { said(c.resolveAllChanges(accept: false), false) }),
                MenuFlyoutItem(text: Text("Reject All Changes and Stop Tracking"), onPressed: { [session] in
                    said(c.resolveAllChanges(accept: false), false)
                    if c.document.trackRevisions { session.onToggleTrackChanges?() }
                }),
            ]),
        ]),
            Chrome.rows([
                Chrome.small(FluentSystemIcons.chevronUp, "Previous", fluent) { [session] in
                    if !c.selectAdjacentChange(forward: false) { session.onStatus?("The document has no tracked changes") }
                },
                Chrome.small(FluentSystemIcons.chevronDown, "Next", fluent) { [session] in
                    if !c.selectAdjacentChange(forward: true) { session.onStatus?("The document has no tracked changes") }
                },
            ]),
        ])
        /// Where Previous / Next landed: the comment's author and text, on the status line.
        func showComment() {
            guard let m = c.currentComment() else { return }
            let text = m.text.split(separator: "\n").joined(separator: " ")
            session.onStatus?("Comment by \(m.author.isEmpty ? "unknown" : m.author): \(text.count > 120 ? String(text.prefix(120)) + "…" : text)")
        }
        let comments = Chrome.group("Comments", fluent, [
            Chrome.big(FluentSystemIcons.comment, "New Comment", fluent) { [session] in session.onNewComment?() },
            Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.delete, "Delete", "Delete the comment", fluent, items: [
                    MenuFlyoutItem(text: Text("Delete"), onPressed: { [session] in
                        // (Says what happened, so the status line never keeps the deleted comment's text: job 71.)
                        let n = c.deleteComments()
                        session.onStatus?(n == 0 ? "No comment here" : n == 1 ? "Comment deleted" : "\(n) comments deleted")
                    }),
                    MenuFlyoutItem(text: Text("Delete All Comments in Document"), onPressed: { [session] in
                        let n = c.deleteAllComments()
                        session.onStatus?(n == 0 ? "The document has no comments" : "\(n) comment\(n == 1 ? "" : "s") deleted")
                    }),
                ]),
                Chrome.small(FluentSystemIcons.chevronUp, "Previous", fluent) { [session] in
                    if c.selectAdjacentComment(forward: false) { showComment() } else { session.onStatus?("The document has no comments") }
                },
                Chrome.small(FluentSystemIcons.chevronDown, "Next", fluent) { [session] in
                    if c.selectAdjacentComment(forward: true) { showComment() } else { session.onStatus?("The document has no comments") }
                },
            ]),
            Chrome.bigToggle(FluentSystemIcons.comment, "Show Comments", session.theme.showComments, fluent) { [session] in session.onShowComments?() },
        ])
        // Protect: the Restrict Editing pane (W-RV-3).
        let protect = Chrome.group("Protect", fluent, [
            Chrome.bigToggle(FluentSystemIcons.lock, "Restrict Editing", session.showRestrictEditing, fluent) { [session] in
                session.onToggleRestrictEditing?()
            },
        ])
        let language = Chrome.group("Language", fluent, [
            Chrome.big(FluentSystemIcons.translate, "Language", fluent) { [session] in session.onLanguageDialog?() },
        ])
        return [proofing, language, comments, tracking, changes, protect]
    }

    // MARK: Home

    private func _home(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        let s = session.summary
        let fontParagraph = fontAndParagraphGroups(fluent)
        let font = fontParagraph[0]
        let paragraph = fontParagraph[1]
        let clipboard = clipboardGroup(fluent)

        // The gallery: four tiles, then every style of the sheet in a menu.
        let sheet = c.document.styles
        var tiles: [Widget] = []
        for id in [RichNamedStyle.normalId, "Title", RichNamedStyle.headingId(1), RichNamedStyle.headingId(2)] {
            guard let entry = sheet[id] else { continue }
            tiles.append(_styleTile(entry, s.styleId == id, fluent) { c.setNamedStyle(id) })
        }
        var more: [MenuFlyoutItemBase] = sheet.styles.map { entry in
            MenuFlyoutItem(text: Text(entry.name, style: _preview(entry, fluent, cap: Self._menuPreviewCap)),
                           leading: Icon(s.styleId == entry.id ? FluentSystemIcons.check : FluentSystemIcons.textT,
                                         size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                           onPressed: { c.setNamedStyle(entry.id) })
        }
        more.append(MenuFlyoutSeparator())
        more.append(MenuFlyoutItem(text: Text("Create a Style…"),
                                   onPressed: { [session] in session.onNewStyleDialog?() }))
        more.append(MenuFlyoutItem(text: Text("Styles Pane"), onPressed: { [session] in session.onToggleStyles?() }))
        if let current = sheet[s.styleId] {
            more.append(MenuFlyoutItem(text: Text("Update \(current.name) to Match Selection"),
                                       onPressed: { [session] in
                                           c.updateStyleToMatchSelection(current.id)
                                           session.onStatus?("\(current.name) now matches the selection")
                                       }))
            more.append(MenuFlyoutItem(text: Text("Modify \(current.name)…"),
                                       onPressed: { [session] in session.onModifyStyle?(current.id) }))
        }
        // The gallery sits in one bordered box, as Word's does.
        let gallery = DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: OfficeAppearance.border(fluent), width: 1),
                                      borderRadius: BorderRadius.all(Radius(circular: 4))),
            child: Padding(padding: EdgeInsets(left: 2, top: 2, right: 2, bottom: 2),
                           child: Row(mainAxisSize: .min, crossAxisAlignment: .center, children: tiles)))
        let styles = Chrome.group("Styles", fluent, [
            gallery, Chrome.gap(2),
            FlatButton(child: Chrome.chevron(fluent), tip: "All styles", width: 16, height: OfficeAppearance.rowHeight(58), menu: more),
        ])

        let editing = Chrome.group("Editing", fluent, [Chrome.rows([
            Chrome.small(FluentSystemIcons.search, "Find", fluent) { [session] in session.onFind?(false) },
            Chrome.small(FluentSystemIcons.textGrammarWand, "Replace", fluent) { [session] in session.onFind?(true) },
            // Word's Select menu: Select All, and Select Objects, the arrow that boxes floating objects (W-ED-4).
            Chrome.menuButton(FluentSystemIcons.textT, "Select", "Select text or objects", fluent, items: [
                MenuFlyoutItem(text: Text("Select All"), onPressed: { c.selectAll() }),
                MenuFlyoutItem(text: Text(c.selectingObjects ? "✓ Select Objects" : "Select Objects"), onPressed: { c.selectingObjects.toggle() }),
                MenuFlyoutItem(text: Text(session.showSelectionPane ? "✓ Selection Pane..." : "Selection Pane..."), onPressed: { [session] in session.onToggleSelectionPane?() }),
            ]),
        ])])

        return [clipboard, font, paragraph, styles, editing]
    }

    /// The Paste chevron: only the choices this app's shell carries out (a shared group must not offer a
    /// command its app never wired; Slides pastes by its own rules and has no Paste Special yet).
    private func _pasteOptions(_ fluent: FluentThemeData) -> [Widget] {
        var items: [MenuFlyoutItemBase] = []
        if session.onPasteMode != nil {
            items += [("Keep Source Formatting", RichDocumentController.PasteMode.keepSource), ("Merge Formatting", .mergeFormatting),
                      ("Picture", .picture), ("Keep Text Only", .textOnly)].map { label, mode in
                MenuFlyoutItem(text: Text(label), onPressed: { [session] in session.onPasteMode?(mode) }) }
        }
        if session.onPasteSpecial != nil {
            if !items.isEmpty { items.append(MenuFlyoutSeparator()) }
            items.append(MenuFlyoutItem(text: Text("Paste Special..."), onPressed: { [session] in session.onPasteSpecial?() }))
        }
        return items.isEmpty ? [] : [Chrome.splitChevron("Paste Options", fluent, items: items)]
    }

    /// Paste, Cut, Copy and Format Painter, acting on the session's text.
    func clipboardGroup(_ fluent: FluentThemeData) -> Widget {
        let c = session.controller
        let s = session.summary
        return Chrome.group("Clipboard", fluent, [
            Chrome.big(FluentSystemIcons.paste, "Paste", fluent) { [session] in
                if session.onShapePaste?() == true { return }
                session.onPaste?(false)
            },
        ] + _pasteOptions(fluent) + [
            Chrome.gap(2),
            Chrome.rows([
                Chrome.small(FluentSystemIcons.cut, "Cut", fluent, enabled: s.hasSelection || session.deck?.selection.isEmpty == false) { [session] in
                    if session.deck?.selection.isEmpty == false, session.onShapeCut?() == true { return }
                    if let d = c.cutSelectionData() { Clipboard.setData(d) }
                    session.onStatus?("Cut")
                },
                Chrome.small(FluentSystemIcons.copy, "Copy", fluent, enabled: s.hasSelection || session.deck?.selection.isEmpty == false) { [session] in
                    if session.deck?.selection.isEmpty == false, session.onShapeCopy?() == true { return }
                    if let d = c.copySelectionData() { Clipboard.setData(d) }
                    session.onStatus?("Copied")
                },
            ] + (session.deck != nil && session.onFormatPainter == nil ? [] : [
                Chrome.small(FluentSystemIcons.paintBrush, s.painting ? "Painting…" : "Format Painter", fluent) { [session] in session.onFormatPainter?() },
            ])),
        ])
    }

    /// Font and Paragraph: Writer's Home groups, shared by Slides, acting on
    /// whatever text the session points at.
    func fontAndParagraphGroups(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        let s = session.summary
        let sizes: [Double] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72]
        let currentSize = session.effectiveFontSize
        let fontRow1 = Chrome.row(([
            SizedBox(width: 140, height: nil, child: ComboBox<String>(
                value: session.effectiveFontFamily,
                // A document's own font, whatever it is, is shown by name;
                // it draws with the nearest shipped face.
                items: OfficeFonts.families(including: session.effectiveFontFamily).map { f in
                    ComboBoxItem<String>(value: f, child: Text(f, style: fluent.typography.body?.copyWith(color: nil)))
                },
                onChanged: { f in c.setFontFamily(f, eastAsianFace: f.map(OfficeFonts.isEastAsianFace) ?? false) }, semanticLabel: "Font")),
            Chrome.gap(),
            FontSizeBox(size: currentSize, sizes: sizes, onSize: { n in c.setFontSize(n) }),
            Chrome.gap(6),
            FlatButton(child: Chrome.sizeArrowIcon(up: true, fluent), tip: "Grow Font (⌘])".keys, keepsPopupOpen: true) { [session] in c.stepFontSize(1, base: session.effectiveFontSize) },
            FlatButton(child: Chrome.sizeArrowIcon(up: false, fluent), tip: "Shrink Font (⌘[)".keys, keepsPopupOpen: true) { [session] in c.stepFontSize(-1, base: session.effectiveFontSize) },
            Chrome.gap(2),
            Chrome.menu(nil, Icon(FluentSystemIcons.textChangeCase, size: Chrome.iconSize,
                                  color: fluent.resources.textFillColorPrimary), fluent, [
                ("Sentence case.", { c.changeCase(.sentence) }),
                ("lowercase", { c.changeCase(.lower) }),
                ("UPPERCASE", { c.changeCase(.upper) }),
                ("Capitalize Each Word", { c.changeCase(.capitalizeWords) }),
                ("tOGGLE cASE", { c.changeCase(.toggle) }),
            ], tip: "Change Case"),
            Chrome.icon(FluentSystemIcons.textClearFormatting, "Clear All Formatting", fluent) { c.clearFormatting() },
        ] + (session.onFontDialog == nil ? [] : [
            Chrome.icon(FluentSystemIcons.textFont, "Font… (\(session.fontDialogKeys))", fluent) { [session] in session.onFontDialog?() },
        ])))
        let fontRow2 = Chrome.row([
            Chrome.toggle(FluentSystemIcons.textBold, "Bold (⌘B)".keys, s.bold, fluent) { c.toggleBold() },
            Chrome.toggle(FluentSystemIcons.textItalic, "Italic (⌘I)".keys, s.italic, fluent) { c.toggleItalic() },
            Chrome.toggle(FluentSystemIcons.textUnderline, "Underline (⌘U)".keys, s.underline, fluent) { c.toggleUnderline() },
            Chrome.toggle(FluentSystemIcons.textStrikethrough, "Strikethrough", s.strikethrough, fluent) { c.toggleStrikethrough() },
            Chrome.toggle(FluentSystemIcons.textSubscript, "Subscript", s.subscript, fluent) { c.setScript(.subscript) },
            Chrome.toggle(FluentSystemIcons.textSuperscript, "Superscript", s.superscript, fluent) { c.setScript(.superscript) },
        ] + (session.deck == nil ? [] : [
            // PowerPoint's Character Spacing: points between letters, on the selection.
            Chrome.menu(nil, Text("AV", style: fluent.typography.body?.copyWith(fontSize: 12, letterSpacing: 2)), fluent,
                        DeckController.characterSpacings.map { name, points in (name, { DeckController.setCharacterSpacing(points, in: c) }) },
                        tip: "Character Spacing"),
        ]) + (session.onFontDialog == nil || session.deck != nil ? [] : [   // Writer only (Slides has the Font dialog but not these); the second row, which has the room (the first one sets the group's width)
            Self._textEffectsMenu(session, fluent),
            Self._eastAsianMenu(session, fluent),
        ]) + [
            Chrome.gap(2),
            Chrome.colorMenu(FluentSystemIcons.highlight, "Text Highlight Color", fluent,
                             colors: OfficeColors.highlight, none: "No Color") { color in c.setHighlight(color) },
            Chrome.colorMenu(FluentSystemIcons.textColor, "Font Color", fluent,
                             colors: OfficeColors.text, none: "Automatic",
                             more: { [session] in session.onMoreColors?() }) { color in c.setTextColor(color) },
        ])
        let font = Chrome.group("Font", fluent, [Chrome.rows([fontRow1, Chrome.vgap(4), fontRow2])])

        let spacingChoices: [(String, () -> Void)] = [1.0, 1.15, 1.5, 2.0, 2.5, 3.0].map { m in
            (String(printf: "%.2f", m), { c.setLineSpacing(m) })
        } + (session.onParagraphDialog == nil ? [] : [(session.deck == nil ? "Paragraph Options…" : "Line Spacing Options…",
                                                        { [session] in session.onParagraphDialog?() })])

        let paraRow1 = Chrome.row([
            Chrome.toggle(FluentSystemIcons.bulletList, "Bullets", s.list == .bullet, fluent) { c.toggleList(.bullet) },
            _listLibrary("Bullet Library", ListLevelFormat.bulletLibrary, c, fluent),
            Chrome.toggle(FluentSystemIcons.numberList, "Numbering", s.list == .numbered, fluent) { c.toggleList(.numbered) },
            _listLibrary("Numbering Library", ListLevelFormat.numberingLibrary, c, fluent),
            Chrome.menuButton(FluentSystemIcons.numberList, "Multilevel List", nil, fluent, items: _multilevelMenu(c)),
            Chrome.gap(2),
            Chrome.icon(FluentSystemIcons.indentDecrease, "Decrease Indent", fluent) { c.indent(-1) },
            Chrome.icon(FluentSystemIcons.indentIncrease, "Increase Indent", fluent) { c.indent(1) },
        ] + (session.deck != nil ? [] : [   // a deck draws no paragraph marks
            Chrome.gap(2),
            Chrome.toggle(FluentSystemIcons.paragraphMarks, "Show/Hide ¶ (⌘⇧8)".keys, session.showMarks, fluent) { [session] in session.onToggleMarks?() },
        ]))
        // W-PA-4: paragraph borders (one thin line in automatic colour; the dialog picks style, width and colour) and shading.
        func paraBorder(_ sides: Set<CellSide>, remove: Bool = false) -> () -> Void {
            { c.setParagraphBorders(sides, remove ? nil : CellBorderLine()) }
        }
        let paraBorderItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("Bottom Border"), onPressed: paraBorder([.bottom])),
            MenuFlyoutItem(text: Text("Top Border"), onPressed: paraBorder([.top])),
            MenuFlyoutItem(text: Text("Left Border"), onPressed: paraBorder([.left])),
            MenuFlyoutItem(text: Text("Right Border"), onPressed: paraBorder([.right])),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("All Borders"), onPressed: paraBorder([.top, .bottom, .left, .right, .insideH])),
            MenuFlyoutItem(text: Text("Outside Borders"), onPressed: paraBorder([.top, .bottom, .left, .right])),
            MenuFlyoutItem(text: Text("Inside Border"), onPressed: paraBorder([.insideH])),
            MenuFlyoutItem(text: Text("No Border"), onPressed: paraBorder([.top, .bottom, .left, .right, .insideH], remove: true)),
        ] + (session.onBordersShadingDialog == nil ? [] : [
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Borders and Shading…"), onPressed: { [session] in session.onBordersShadingDialog?() }),
        ])
        // In Writer each button means the side it shows, whatever the paragraph's direction (W-PA-5).
        let align: (ParagraphAlignment) -> Void = session.deck == nil ? { c.setAlignmentShown($0) } : { c.setAlignment($0) }
        let paraRow2 = Chrome.row([
            Chrome.toggle(FluentSystemIcons.alignLeft, "Align Left", s.alignment == .left, fluent) { align(.left) },
            Chrome.toggle(FluentSystemIcons.alignCenter, "Center", s.alignment == .center, fluent) { align(.center) },
            Chrome.toggle(FluentSystemIcons.alignRight, "Align Right", s.alignment == .right, fluent) { align(.right) },
            Chrome.toggle(FluentSystemIcons.alignJustify, "Justify", s.alignment == .justify, fluent) { align(.justify) },
        ] + (session.deck != nil ? [] : [
            // W-PA-5: Word's Left-to-Right / Right-to-Left Text Direction (Ctrl+Left Shift / Ctrl+Right Shift).
            Chrome.gap(2),
            Chrome.toggle(FluentSystemIcons.paragraphDirectionLeft, "Left-to-Right Text Direction", !s.rightToLeft, fluent) {
                c.setParagraphDirection(rightToLeft: false) },
            Chrome.toggle(FluentSystemIcons.paragraphDirectionRight, "Right-to-Left Text Direction", s.rightToLeft, fluent) {
                c.setParagraphDirection(rightToLeft: true) },
        ]) + [
            Chrome.gap(2),
            Chrome.menu(nil, Icon(FluentSystemIcons.lineSpacing, size: Chrome.iconSize,
                                  color: fluent.resources.textFillColorPrimary), fluent, spacingChoices, tip: "Line Spacing"),
            Chrome.colorMenu(FluentSystemIcons.highlight, "Shading", fluent,
                             colors: OfficeColors.highlight, none: "No Shading") { col in c.setParagraphShading(col) },
            Chrome.menuButton(FluentSystemIcons.table, "Borders", "Borders", fluent, items: paraBorderItems),
        ])
        let paragraph = Chrome.group("Paragraph", fluent, [Chrome.rows([paraRow1, Chrome.vgap(4), paraRow2])])
        return [font, paragraph]
    }

    /// A gallery tile: the style's look on "AaBb", its name under it.
    private func _styleTile(_ entry: RichNamedStyle, _ on: Bool, _ fluent: FluentThemeData,
                            action: @escaping () -> Void) -> Widget {
        let look = _preview(entry, fluent, cap: 18, onAccent: on)
        return FlatButton(child: Column(mainAxisAlignment: .center, crossAxisAlignment: .center, children: [
                        Text("AaBb", style: look),
                        Chrome.vgap(2),
                        Text(entry.name, style: fluent.typography.caption, softWrap: false),
                    ]), checked: on, width: 74 * SystemDisplay.current.chromeTextScale, height: OfficeAppearance.rowHeight(54), action: action)
    }

    /// Menu previews cap at 14pt. This used to be 13 because exactly 14pt
    /// drew with stretched letters — the engine's and the bridge's copies
    /// of Skia handing out the same typeface IDs, fixed in the bridge
    /// (engine: "keep this library's typeface IDs out of the engine's
    /// range"). OFFICE_STYLE_PREVIEW_CAP overrides it for a re-check.
    private static let _menuPreviewCap = Double(ProcessInfo.processInfo.environment["OFFICE_STYLE_PREVIEW_CAP"] ?? "") ?? 14

    /// The style's character look, sized to fit chrome.
    private func _preview(_ entry: RichNamedStyle, _ fluent: FluentThemeData, cap: Double,
                          onAccent: Bool = false) -> Flutter.TextStyle {
        let size = min(cap, (entry.char.fontSize ?? session.theme.fontSize) * 0.85)
        let color = onAccent ? fluent.accentColor.defaultBrushFor(fluent.brightness)
            : Self._legible(entry.char.color, fluent) ?? OfficeAppearance.ink(fluent)
        return Flutter.TextStyle(color: color, fontSize: max(9, size),
                                 fontWeight: entry.char.bold ? .bold : .normal,
                                 fontStyle: entry.char.italic ? .italic : .normal,
                                 fontFamily: (entry.char.fontFamily ?? session.theme.fontFamily).map(OfficeFonts.drawn))
    }

    /// A style's own colour where it can be read on the chrome. A
    /// document is dark ink on white paper whatever the theme, and the
    /// ribbon in the dark theme is dark too: Title's navy and Subtitle's
    /// grey were all but invisible there (seen 2026-10-13, the gallery
    /// tile and half of the all-styles menu). Such a colour is lifted
    /// towards the chrome's ink, keeping its hue.
    private static func _legible(_ color: Color?, _ fluent: FluentThemeData) -> Color? {
        guard let color, fluent.brightness == .dark, color.computeLuminance() < 0.3 else { return color }
        return Color.lerp(color, OfficeAppearance.ink(fluent), 0.65) ?? color
    }

    private static func _fmt(_ n: Double) -> String {
        n == n.rounded() ? String(Int(n)) : String(printf: "%.1f", n)
    }

    // MARK: Insert

    private func _insert(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        // Word's Symbol gallery: the 20 most recently used symbols (shared with the Symbol
        // dialog), filled from Word's defaults; picking one moves it to the front.
        // The gallery's symbols from a face that has them, in their text form (☺ not the emoji).
        let symbolItems: [MenuFlyoutItemBase] = SymbolData.gallery(SymbolData.decodeRecent(OfficeSettings.string(SymbolPickerState.recentKey)))
            .compactMap { v in Unicode.Scalar(v).map { u in
                MenuFlyoutItem(text: Text(SymbolData.shown(v) + "  " + SymbolData.name(v), style: TextStyle(fontFamilyFallback: SymbolData.glyphFaces)),
                               onPressed: {
                    c.insertSymbol(String(Character(u)), font: nil)
                    let recent = SymbolData.remember(v, in: SymbolData.decodeRecent(OfficeSettings.string(SymbolPickerState.recentKey)))
                    OfficeSettings.setString(SymbolPickerState.recentKey, SymbolData.encodeRecent(recent))
                }) as MenuFlyoutItemBase } }
            + [MenuFlyoutItem(text: Text("More Symbols…"), onPressed: { [session] in session.onSymbolDialog?() })]
        let shapeChoices: [(String, () -> Void)] = [("Rectangle", "rect"), ("Rounded Rectangle", "roundRect"), ("Oval", "ellipse"),
                                                    ("Triangle", "triangle"), ("Right Arrow", "rightArrow")]
            .map { name, preset in (name, { [session] in
                // The shape waits for a click or drag on the page, and is made where the user puts it.
                c.pendingShape = { x, y, w, h in
                    TextBoxInsert.makeShape(preset: preset, width: w, height: h, number: TextBoxInsert.nextShapeNumber(in: c.document), page: (x, y))
                }
                session.onStatus?("Click on the page, or drag, to draw the \(name.lowercased())")
            }) }
        return [
            Chrome.group("Pages", fluent, [
                Chrome.big(FluentSystemIcons.pageBreak, "Page Break", fluent) { c.insertPageBreak() },
            ]),
            Chrome.group("Tables", fluent, [_tableMenu(fluent)]),
            Chrome.group("Illustrations", fluent, [
                Chrome.big(FluentSystemIcons.image, "Pictures", fluent) { [session] in session.onInsertPicture?() },
                Chrome.big(FluentSystemIcons.textT, "Text Box", fluent) { [session] in
                    if let box = TextBoxInsert.make() { c.insertImage(box) } else { session.onStatus?("Could not insert a text box") }
                },
                Chrome.menu(Text("Shapes"), Icon(FluentSystemIcons.shapes, size: Chrome.iconSize,
                                                 color: fluent.resources.textFillColorPrimary), fluent, shapeChoices),
                // SmartArt: a new diagram of three empty nodes in line at the caret, laid out from the chosen layout.
                Chrome.menu(Text("SmartArt"), Icon(FluentSystemIcons.shapes, size: Chrome.iconSize,
                                                   color: fluent.resources.textFillColorPrimary), fluent,
                            SmartArtCatalog.layouts.map { layout in (layout.name, { [session] in
                                if !WordSmartArt.insert(layout, into: c) { session.onStatus?("Could not insert SmartArt") }
                            }) }),
                // A chart of Word's sample data at the caret, its data opened beside it as Word opens its sheet.
                Chrome.menu(Text("Chart"), Icon(FluentSystemIcons.chartColumn, size: Chrome.iconSize,
                                                color: fluent.resources.textFillColorPrimary), fluent,
                            ChartType.allCases.map { type in (type.name, { [session] in
                                if WordChartInsert.insert(type, into: c) { session.onChartData?(true) }
                                else { session.onStatus?("Could not insert a chart") }
                            }) }),
            ]),
            Chrome.group("Links", fluent, [
                Chrome.big(FluentSystemIcons.link, "Link", fluent) { [session] in session.onLink?() },
                Chrome.rows([
                    Chrome.small(FluentSystemIcons.link, "Bookmark", fluent) { [session] in session.onBookmarkDialog?() },
                    Chrome.small(FluentSystemIcons.link, "Cross-reference", fluent) { [session] in session.onCrossReferenceDialog?() },
                ]),
            ]),
            Chrome.group("Header & Footer", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.header, "Header", fluent) { [session] in session.onHeaderFooter?() },
                Chrome.small(FluentSystemIcons.footer, "Footer", fluent) { [session] in session.onHeaderFooter?() },
                Chrome.small(FluentSystemIcons.pageNumber, "Page Number", fluent) { [session] in if !c.togglePageNumbers() { session.onHeaderFooter?() } },
            ])]),
            Chrome.group("Text", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.document, "Date & Time", fluent) { [session] in session.onDateTimeDialog?() },
                Chrome.menu(Text("Quick Parts"), Icon(FluentSystemIcons.document, size: Chrome.iconSize,
                                                      color: fluent.resources.textFillColorPrimary), fluent,
                            [("Field...", { [session] in session.onFieldDialog?() }),
                             ("Update Fields (F9)", { [session] in session.onUpdateFields?() })]),
                // WordArt sits in the Text group, as in Word.
                Chrome.menu(Text("WordArt"), Icon(FluentSystemIcons.textT, size: Chrome.iconSize,
                                                  color: fluent.resources.textFillColorPrimary), fluent,
                            TextBoxInsert.wordArtStyles.indices.map { k in (TextBoxInsert.wordArtStyles[k].name, { [session] in
                                if let art = TextBoxInsert.makeWordArt(style: k, number: TextBoxInsert.nextShapeNumber(in: c.document)) { c.insertImage(art) }
                                else { session.onStatus?("Could not insert WordArt") }
                            }) }),
                Chrome.menu(Text("Drop Cap"), Icon(FluentSystemIcons.textFont, size: Chrome.iconSize,
                                                   color: fluent.resources.textFillColorPrimary), fluent,
                            [("None", { [session] in session.onDropCap?(.init(position: .none)) }),
                             ("Dropped", { [session] in session.onDropCap?(.init(position: .drop)) }),
                             ("In Margin", { [session] in session.onDropCap?(.init(position: .margin)) }),
                             ("Drop Cap Options...", { [session] in session.onDropCapDialog?() })]),
            ])]),
            Chrome.group("Symbols", fluent, [
                Chrome.menu(Text("Equation"), Icon(FluentSystemIcons.mathFormula, size: Chrome.iconSize,
                                                   color: fluent.resources.textFillColorPrimary), fluent,
                            [("Insert New Equation", { [session] in session.onEquationDialog?() })]),
                Chrome.menu(Text("Symbol"), Icon(FluentSystemIcons.symbols, size: Chrome.iconSize,
                                                 color: fluent.resources.textFillColorPrimary), fluent, [], tail: symbolItems),
            ]),
        ]
    }

    /// Insert → Table: preset sizes, then the row commands and Delete
    /// Table, which light up inside a table.
    /// Home > Multilevel List: the gallery, then Change List Level (levels 1 to 9,
    /// for list items) and Define New Multilevel List.
    private func _multilevelMenu(_ c: RichDocumentController) -> [MenuFlyoutItemBase] {
        var items: [MenuFlyoutItemBase] = ListLevelFormat.multilevelLibrary.map { scheme in
            MenuFlyoutItem(text: Text(scheme.name), onPressed: { c.setMultilevelFormat(scheme.levels) })
        }
        items.append(MenuFlyoutSeparator())
        if let current = c.currentListLevel {
            let scheme = c.multilevelScheme
            let list = c.document.paragraphs[c.selection.focus.paragraph].style.list
            items.append(MenuFlyoutSubItem(text: Text("Change List Level"), items: (0 ..< 9).map { l in
                let shown = list == .bullet ? ListLevelFormat.defaultBullet(l) : scheme[l].sample(1)
                return MenuFlyoutItem(text: Text("Level \(l + 1)   \(shown)"), onPressed: { c.setListLevel(l) }, selected: l == current)
            }))
        } else {
            items.append(MenuFlyoutItem(text: Text("Change List Level"), onPressed: nil))
        }
        if session.onMultilevelDialog != nil {
            items.append(MenuFlyoutItem(text: Text("Define New Multilevel List…"), onPressed: { [session] in session.onMultilevelDialog?() }))
        }
        if session.onListStyleDialog != nil {
            items.append(MenuFlyoutItem(text: Text("Define New List Style…"), onPressed: { [session] in session.onListStyleDialog?() }))
        }
        // The document's list styles, as Word lists them under List Styles.
        let styles = c.listStyles
        if !styles.isEmpty {
            items.append(MenuFlyoutSeparator())
            items.append(MenuFlyoutItem(text: Text("List Styles"), onPressed: nil))
            for s in styles { items.append(MenuFlyoutItem(text: Text(s.name), onPressed: { c.applyListStyle(s.id) })) }
        }
        return items
    }

    /// The chevron beside Bullets or Numbering: Word's library of formats,
    /// each previewed as its first three items.
    private func _listLibrary(_ tip: String, _ library: [ListLevelFormat],
                              _ c: RichDocumentController, _ fluent: FluentThemeData) -> Widget {
        let level = c.document.paragraphs[c.selection.focus.paragraph].style.listLevel
        let current = c.currentListFormat?.asLibraryEntry(atLevel: level)
        let items: [MenuFlyoutItemBase] = library.map { f in
            let preview = f.format == .bullet ? "\(f.text)  \(f.text)  \(f.text)" : "\(f.sample(1))  \(f.sample(2))  \(f.sample(3))"
            return MenuFlyoutItem(text: Text(preview), onPressed: { c.setListFormat(f) }, selected: f == current)
        }
        var all = items
        let isBullet = library.allSatisfy { $0.format == .bullet }
        if session.onListFormatDialog != nil {
            all.append(MenuFlyoutSeparator())
            all.append(MenuFlyoutItem(text: Text(isBullet ? "Define New Bullet…" : "Define New Number Format…"),
                                      onPressed: { [session] in session.onListFormatDialog?(isBullet) }))
        }
        if session.onBulletLookDialog != nil {
            if session.onListFormatDialog == nil { all.append(MenuFlyoutSeparator()) }
            all.append(MenuFlyoutItem(text: Text("Bullet Size and Color…"),
                                      onPressed: c.document.paragraphs[c.selection.focus.paragraph].style.list != nil
                                          ? { [session] in session.onBulletLookDialog?() } : nil))
        }
        if library.contains(where: { $0.format != .bullet }) {
            all.append(MenuFlyoutSeparator())
            all.append(MenuFlyoutItem(text: Text("Restart at 1"), onPressed: c.isNumberedItem ? { c.restartNumbering() } : nil))
            all.append(MenuFlyoutItem(text: Text("Continue Numbering"), onPressed: c.canContinueNumbering ? { c.continueNumbering() } : nil))
            if session.onNumberingValueDialog != nil {
                all.append(MenuFlyoutItem(text: Text("Set Numbering Value…"), onPressed: c.isNumberedItem ? { [session] in session.onNumberingValueDialog?() } : nil))
            }
        }
        return Chrome.splitChevron(tip, fluent, items: all)
    }

    /// The Select menu's tools and dialogs, each only when this app's shell carries it out (Slides tables
    /// share this tab but draw with the deck's pen and have no table dialogs yet).
    private func _tableTools() -> [MenuFlyoutItemBase] {
        let c = session.controller
        var out: [MenuFlyoutItemBase] = []
        if session.onTableTool != nil {
            var tool = session.tableTool
            if let deck = session.deck { tool = deck.tableTool == .draw ? "draw" : deck.tableTool == .erase ? "erase" : nil }
            out += [MenuFlyoutSeparator(),
                    MenuFlyoutItem(text: Text(tool == "draw" ? "Draw Table ✓" : "Draw Table"), onPressed: { [session] in session.onTableTool?("draw") }),
                    MenuFlyoutItem(text: Text(tool == "erase" ? "Eraser ✓" : "Eraser"), onPressed: { [session] in session.onTableTool?("erase") })]
        }
        var dialogs: [MenuFlyoutItemBase] = []
        if session.onTablePropertiesDialog != nil {
            dialogs.append(MenuFlyoutItem(text: Text("Table Properties…"), onPressed: { [session] in session.onTablePropertiesDialog?() }))
        }
        if session.onFormulaDialog != nil {
            dialogs.append(MenuFlyoutItem(text: Text("Formula…"), onPressed: c.canInsertFormula ? { [session] in session.onFormulaDialog?() } : nil))
        }
        if session.onSortTableDialog != nil {
            dialogs.append(MenuFlyoutItem(text: Text("Sort…"), onPressed: c.canSortTable ? { [session] in session.onSortTableDialog?() } : nil))
        }
        if session.onConvertTextTableDialog != nil {
            dialogs.append(MenuFlyoutItem(text: Text("Convert Table to Text…"), onPressed: { [session] in session.onConvertTextTableDialog?(false) }))
        }
        if !dialogs.isEmpty { out += [MenuFlyoutSeparator()] + dialogs }
        return out
    }

    private func _tableMenu(_ fluent: FluentThemeData) -> Widget {
        let c = session.controller
        let inCell = c.isInCell
        var items: [MenuFlyoutItemBase] = []
        items.append(TableGridMenuItem(onChoose: { [session] rows, cols in
            c.insertTable(rows: rows, columns: cols, textWidth: session.pageSetup.contentWidth)
            session.onStatus?("Inserted a \(cols) × \(rows) table")
        }))
        items.append(MenuFlyoutSeparator())
        items.append(MenuFlyoutItem(text: Text("Insert Table…"), onPressed: { [session] in session.onInsertTableDialog?() }))
        items.append(MenuFlyoutItem(text: Text("Convert Text to Table…"), onPressed: c.canConvertTextToTable ? { [session] in session.onConvertTextTableDialog?(true) } : nil))
        items.append(MenuFlyoutSeparator())
        items.append(MenuFlyoutItem(text: Text("Insert Row Above"), onPressed: inCell ? { c.insertRow(below: false) } : nil))
        items.append(MenuFlyoutItem(text: Text("Insert Row Below"), onPressed: inCell ? { c.insertRow(below: true) } : nil))
        items.append(MenuFlyoutItem(text: Text("Delete Row"), onPressed: inCell ? { c.deleteRow() } : nil))
        items.append(MenuFlyoutSeparator())
        items.append(MenuFlyoutItem(text: Text("Delete Table"), onPressed: inCell ? { c.deleteTable() } : nil))
        return Chrome.menuButton(FluentSystemIcons.table, "Table", nil, fluent, items: items)
    }

    // MARK: Table Layout

    /// Table Design for a Writer table: the Table Style Options (Word's tblLook switches).
    private func _tableDesign(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        guard let t = c.currentCell?.table else { return [] }
        let look = c.tableLook(of: t)
        func on(_ bit: Int) -> Bool { look & bit != 0 }
        func toggle(_ bit: Int) { c.setTableLook(bit, on: !on(bit)) }
        // Table Styles: Word's built-in styles, a submenu per family (plain + Accent 1-6), swatched with the theme's accent.
        let palette = TableStyleGallery.palette(of: c.document)
        let current = c.document.tableStyleIds[t]
        func item(_ e: TableStyleGallery.Entry) -> MenuFlyoutItemBase {
            MenuFlyoutItem(text: Text(e.id == current ? "\(e.name) ✓" : e.name),
                           leading: SizedBox(width: 14, height: 14, child: DecoratedBox(decoration: BoxDecoration(
                               color: TableStyleGallery.swatch(e, palette: palette),
                               border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1)))),
                           onPressed: { TableStyleGallery.apply(e.id, to: c) })
        }
        var styleItems: [MenuFlyoutItemBase] = []
        for (group, entries) in TableStyleGallery.groups {
            if group == "Plain Tables" {
                styleItems.append(MenuFlyoutSubItem(text: Text(group), items: entries.map(item)))
                continue
            }
            var families: [String: [TableStyleGallery.Entry]] = [:]
            var order: [String] = []
            for e in entries {
                let fam = e.name.rangeOfSubstring(" - Accent").map { String(e.name[..<$0.lowerBound]) } ?? e.name
                if families[fam] == nil { order.append(fam) }
                families[fam, default: []].append(e)
            }
            for fam in order { styleItems.append(MenuFlyoutSubItem(text: Text(fam), items: families[fam]!.map(item))) }
        }
        styleItems.append(MenuFlyoutSeparator())
        styleItems.append(MenuFlyoutItem(text: Text("Clear"), onPressed: current == nil ? nil : { TableStyleGallery.apply("TableNormal", to: c) }))
        let styles = Chrome.group("Table Styles", fluent, [
            Chrome.menuButton(FluentSystemIcons.table, "Table Styles", "Choose a table style", fluent, items: styleItems),
        ])
        return [styles, Chrome.group("Table Style Options", fluent, [
            Chrome.rows([
                Chrome.textToggle("Header Row", on(TableLook.firstRow), fluent) { toggle(TableLook.firstRow) },
                Chrome.textToggle("Total Row", on(TableLook.lastRow), fluent) { toggle(TableLook.lastRow) },
                Chrome.textToggle("Banded Rows", !on(TableLook.noRowBands), fluent) { toggle(TableLook.noRowBands) },
            ]),
            Chrome.rows([
                Chrome.textToggle("First Column", on(TableLook.firstColumn), fluent) { toggle(TableLook.firstColumn) },
                Chrome.textToggle("Last Column", on(TableLook.lastColumn), fluent) { toggle(TableLook.lastColumn) },
                Chrome.textToggle("Banded Columns", !on(TableLook.noColumnBands), fluent) { toggle(TableLook.noColumnBands) },
            ]),
        ])]
    }

    private func _tableLayout(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        let rows = Chrome.group("Rows & Columns", fluent, [
            Chrome.rows([
                Chrome.small(FluentSystemIcons.chevronUp, "Insert Above", fluent) { c.insertRow(below: false) },
                Chrome.small(FluentSystemIcons.chevronDown, "Insert Below", fluent) { c.insertRow(below: true) },
                Chrome.small(FluentSystemIcons.delete, "Delete Row", fluent) { c.deleteRow() },
            ]),
            Chrome.gap(8),
            Chrome.rows([
                Chrome.small(FluentSystemIcons.chevronLeft, "Insert Left", fluent) { c.insertColumn(after: false) },
                Chrome.small(FluentSystemIcons.chevronRight, "Insert Right", fluent) { c.insertColumn(after: true) },
                Chrome.small(FluentSystemIcons.delete, "Delete Column", fluent) { c.deleteColumn() },
            ]),
        ])
        let select = Chrome.group("Select", fluent, [Chrome.rows([
            Chrome.menuButton(FluentSystemIcons.table, "Select", "Select cells", fluent, items: [
                MenuFlyoutItem(text: Text("Select Row"), onPressed: { c.selectRow() }),
                MenuFlyoutItem(text: Text("Select Column"), onPressed: { c.selectColumn() }),
                MenuFlyoutItem(text: Text("Select Table"), onPressed: { c.selectTable() }),
            ] + _tableTools()),
            Chrome.small(FluentSystemIcons.delete, "Delete Table", fluent) { c.deleteTable() },
            Chrome.menuButton(FluentSystemIcons.table, "Merge", "Merge cells, split cells, split the table", fluent, items: [
                MenuFlyoutItem(text: Text("Merge Cells"), onPressed: {
                    if c.selection.block != nil || c.selectedCellsInRow.count > 1 || c.selectedCellsInColumn.count > 1 { c.mergeCells() } }),
            ] + (session.onSplitCellDialog == nil ? [] : [
                MenuFlyoutItem(text: Text("Split Cell…"), onPressed: { if c.currentCell != nil { self.session.onSplitCellDialog?() } }),
            ]) + [
                MenuFlyoutItem(text: Text("Split Table"), onPressed: { if c.canSplitTable { c.splitTable() } }),
            ]),
        ])])
        let style = c.currentTableStyle ?? TableStyle()
        let row = c.currentCell?.row ?? 0
        let size = Chrome.group("Cell Size", fluent, [
            Chrome.rows([
                Chrome.spinner("Row Height", style.rowHeights[row] ?? 0, fluent, step: 2, shown: style.rowHeights[row].map { "\(Int($0.rounded())) pt" } ?? "Auto") { v in
                    c.setRowHeight(v < 1 ? nil : v, exact: style.rowsExactHeight.contains(row))
                },
                Chrome.vgap(2),
                Chrome.spinner("Indent", style.indent, fluent, step: 6, minimum: -72) { v in c.setTableIndent(v) },
            ]),
            Chrome.rows([
                Chrome.small(FluentSystemIcons.columns, "Distribute Columns", fluent) { c.distributeColumns() },
                Chrome.small(FluentSystemIcons.table, "Distribute Rows", fluent) { c.distributeRows() },
            ]),
        ])
        // Word's nine Align buttons: top / center / bottom by left / center / right.
        let alignItems: [MenuFlyoutItemBase] = [("top", "Top"), ("center", "Center"), ("bottom", "Bottom")].flatMap { v in
            [(ParagraphAlignment.left, "Left"), (.center, "Center"), (.right, "Right")].map { h -> MenuFlyoutItemBase in
                MenuFlyoutItem(text: Text("Align \(v.1) \(h.1)"), onPressed: { c.setCellAlignment(vertical: v.0, horizontal: h.0) })
            }
        }
        let directionItems: [MenuFlyoutItemBase] = [MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Horizontal Text"), onPressed: { c.setCellTextDirection(.horizontal) }),
            MenuFlyoutItem(text: Text("Rotate Text Down"), onPressed: { c.setCellTextDirection(.down) }),
            MenuFlyoutItem(text: Text("Rotate Text Up"), onPressed: { c.setCellTextDirection(.up) }),
        ]
        let tableAlignItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("Table Left"), onPressed: { c.setTableAlignment(.left) }),
            MenuFlyoutItem(text: Text("Table Center"), onPressed: { c.setTableAlignment(.center) }),
            MenuFlyoutItem(text: Text("Table Right"), onPressed: { c.setTableAlignment(.right) }),
        ]
        func marginItems(_ label: String, _ v: Double) -> MenuFlyoutItem {
            MenuFlyoutItem(text: Text(label), onPressed: { c.setTableCellMargins(top: v == 0 ? 0 : v / 2.7, left: v, bottom: v == 0 ? 0 : v / 2.7, right: v) })
        }
        let marginsItems: [MenuFlyoutItemBase] = [marginItems("Cell Margins: None", 0), marginItems("Cell Margins: Narrow (2.7 pt)", 2.7),
                                                  marginItems("Cell Margins: Normal (5.4 pt)", 5.4), marginItems("Cell Margins: Wide (10.8 pt)", 10.8)]
        let tableWidthItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("Table Width: Auto"), onPressed: { c.setTableWidth() }),
            MenuFlyoutItem(text: Text("Table Width: 100%"), onPressed: { c.setTableWidth(percent: 100, textWidth: self.session.pageSetup.contentWidth) }),
            MenuFlyoutItem(text: Text("Table Width: 75%"), onPressed: { c.setTableWidth(percent: 75, textWidth: self.session.pageSetup.contentWidth) }),
            MenuFlyoutItem(text: Text("Table Width: 50%"), onPressed: { c.setTableWidth(percent: 50, textWidth: self.session.pageSetup.contentWidth) }),
        ]
        let autoFitItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("AutoFit to Contents"), onPressed: { c.autoFitTable(.contents) }),
            MenuFlyoutItem(text: Text("AutoFit to Window"), onPressed: { c.autoFitTable(.window) }),
            MenuFlyoutItem(text: Text("Fixed Column Width"), onPressed: { c.autoFitTable(.fixed) }),
        ]
        let alignment = Chrome.group("Alignment", fluent, [
            Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.table, "Cell Alignment", "Vertical alignment of the cell's text", fluent, items: alignItems + directionItems),
                Chrome.menuButton(nil, "Table Alignment", "Where the table stands between the margins", fluent, items: tableAlignItems),
                Chrome.menuButton(nil, "Table Width", "The table's width", fluent, items: tableWidthItems),
            ]),
            Chrome.gap(8),
            Chrome.rows([
                Chrome.menuButton(nil, "Cell Margins", "Margins inside the table's cells", fluent, items: marginsItems),
                Chrome.menuButton(nil, "AutoFit", "Fit the table to its contents, the window, or fixed widths", fluent, items: autoFitItems),
                Chrome.small(FluentSystemIcons.table, style.rowsCantSplit.contains(row) ? "Row Cannot Break" : "Row May Break", fluent) { c.setRowsMayBreak(style.rowsCantSplit.contains(row)) },
            ]),
        ])
        // The pen is read when a menu item is chosen, not when the ribbon builds.
        func apply(_ sides: [CellSide], _ line: CellBorderLine? = nil) -> () -> Void {
            { [session] in
                let l = line ?? session.cellPen
                c.setCellBorders(Dictionary(uniqueKeysWithValues: sides.map { ($0, l) }))
            }
        }
        let borderItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("Bottom Border"), onPressed: apply([.bottom])),
            MenuFlyoutItem(text: Text("Top Border"), onPressed: apply([.top])),
            MenuFlyoutItem(text: Text("Left Border"), onPressed: apply([.left])),
            MenuFlyoutItem(text: Text("Right Border"), onPressed: apply([.right])),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("All Borders"), onPressed: apply(CellSide.allCases)),
            MenuFlyoutItem(text: Text("Outside Borders"), onPressed: apply([.top, .bottom, .left, .right])),
            MenuFlyoutItem(text: Text("Inside Borders"), onPressed: apply([.insideH, .insideV])),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("No Border"), onPressed: apply(CellSide.allCases, .none)),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Borders and Shading…"), onPressed: { [session] in session.onBordersShadingDialog?() }),
        ]
        let styleItems: [MenuFlyoutItemBase] = ["single", "double", "dashed", "dotted"].map { st in
            MenuFlyoutItem(text: Text(st.prefix(1).uppercased() + st.dropFirst() + " Line"), onPressed: { [session] in
                session.cellPen.style = st })
        }
        let widthItems: [MenuFlyoutItemBase] = CellBorderLine.widths.map { w in
            MenuFlyoutItem(text: Text("\(widthLabel(w)) pt"), onPressed: { [session] in
                session.cellPen.width = w })
        }
        let penColors = Chrome.colorMenu(FluentSystemIcons.textColor, "Pen Color", fluent,
                                         colors: OfficeColors.text, none: "Automatic") { [session] col in
            session.cellPen.color = col }
        let shading = Chrome.colorMenu(FluentSystemIcons.highlight, "Shading", fluent,
                                       colors: OfficeColors.highlight, none: "No Shading") { col in
            c.setCellShading(col) }
        let borders = Chrome.group("Borders & Shading", fluent, [
            Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.table, "Borders", "Borders", fluent, items: borderItems),
                Chrome.menuButton(nil, "Line Style", "Border line style", fluent, items: styleItems),
                Chrome.menuButton(nil, "Line Width", "Border line width", fluent, items: widthItems),
            ]),
            Chrome.gap(8),
            Chrome.rows([shading, penColors]),
        ])
        let look = Chrome.group("Table Style", fluent, [Chrome.rows([
            Chrome.textToggle("Table Borders", style.borders, fluent) { c.setTableStyle { $0.borders.toggle() } },
            Chrome.textToggle("Header Row", style.headerRow, fluent) { c.setTableStyle { $0.headerRow.toggle() } },
            Chrome.small(FluentSystemIcons.header, style.headerRow ? "Repeat Header: On" : "Repeat Header: Off", fluent) { c.setRepeatedHeaderRows(style.headerRow ? 0 : max(1, row + 1)) },
        ])])
        // PowerPoint's Layout tab: no table indent, width, alignment, AutoFit or row breaks (a slide table has
        // none), borders live on Table Design, and Cell Margins set the chosen cells' own insets (a:tcPr marL..).
        if let deck = session.deck {
            let shape = deck.currentSlide.shapes.first { $0.kind == .table && $0.text === c }
            let grid = shape.map(DeckController.drawnGrid) ?? []
            let col = c.currentCell?.column ?? 0
            func pt(_ v: Double) -> String { let r = (v * 10).rounded() / 10; return r == r.rounded() ? "\(Int(r)) pt" : "\(r) pt" }
            let slideSize = Chrome.group("Cell Size", fluent, [
                Chrome.rows([
                    Chrome.spinner("Row Height", style.rowHeights[row] ?? 0, fluent, step: 2, shown: style.rowHeights[row].map { "\(Int($0.rounded())) pt" } ?? "Auto") { v in
                        c.setRowHeight(v < 1 ? nil : v)
                    },
                    Chrome.vgap(2),
                    Chrome.spinner("Column Width", col < grid.count ? grid[col] : 0, fluent, step: 7.2, minimum: 1, shown: col < grid.count ? pt(grid[col]) : nil) { v in
                        c.setColumnWidth(v, drawn: grid)
                    },
                ]),
                Chrome.rows([
                    Chrome.small(FluentSystemIcons.columns, "Distribute Columns", fluent) { c.distributeColumns() },
                    Chrome.small(FluentSystemIcons.table, "Distribute Rows", fluent) { c.distributeRows() },
                ]),
            ])
            let slideAlignment = Chrome.group("Alignment", fluent, [Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.table, "Cell Alignment", "Where the cell's text stands, across and down", fluent, items: alignItems + directionItems),
                Chrome.menuButton(nil, "Cell Margins", "Margins inside the chosen cells", fluent, items: Self.slideCellMarginPresets.map { p -> MenuFlyoutItemBase in
                    MenuFlyoutItem(text: Text("Cell Margins: \(p.name)"), onPressed: { c.setCellMargins(top: p.top, left: p.side, bottom: p.top, right: p.side) })
                } + [MenuFlyoutSeparator(), MenuFlyoutItem(text: Text("Custom Margins…"), onPressed: { self.session.onCellMarginsDialog?() })]),
            ])])
            guard let shape else { return [select, rows, slideSize, slideAlignment] }
            // Table Size: the grid and the rows scale to the new width or height; with the lock on, the other follows.
            let f = shape.frame, locked = shape.aspectLocked, insets = shape.insets.top + shape.insets.bottom
            let tableSize = Chrome.group("Table Size", fluent, [
                Chrome.rows([
                    Chrome.spinner("Height", f.height, fluent, step: 7.2, minimum: 1, shown: pt(f.height)) { v in
                        c.scaleTable(kx: locked ? v / max(1, f.height) : 1, rowsHeight: v - insets, drawn: grid)
                    },
                    Chrome.vgap(2),
                    Chrome.spinner("Width", f.width, fluent, step: 7.2, minimum: 1, shown: pt(f.width)) { v in
                        let k = v / max(1, f.width)
                        c.scaleTable(kx: k, rowsHeight: locked ? f.height * k - insets : nil, drawn: grid)
                    },
                ]),
                Chrome.rows([
                    Chrome.textToggle("Lock Aspect Ratio", locked, fluent) { deck.setAspectLock(shape, !locked) },
                ]),
            ])
            return [select, rows, tableSize, slideSize, slideAlignment]
        }
        // Word's Data group: Sort, Convert to Text and Formula (also on Select's menu), Repeat Header Rows.
        let data = Chrome.group("Data", fluent, [Chrome.rows([
            Chrome.small(FluentSystemIcons.sort, "Sort", fluent, enabled: c.canSortTable) { [session] in session.onSortTableDialog?() },
            Chrome.small(FluentSystemIcons.header, "Repeat Header Rows", fluent, checked: style.headerRow) { c.setRepeatedHeaderRows(style.headerRow ? 0 : max(1, row + 1)) },
        ]), Chrome.gap(8), Chrome.rows([
            Chrome.small(FluentSystemIcons.textT, "Convert to Text", fluent) { [session] in session.onConvertTextTableDialog?(false) },
            Chrome.small(FluentSystemIcons.mathFormula, "Formula", fluent, enabled: c.canInsertFormula) { [session] in session.onFormulaDialog?() },
        ])])
        return [select, rows, size, alignment, borders, look, data]
    }

    /// PowerPoint's Cell Margins presets, in points: Normal is its default 0.05" top and bottom, 0.1" sides.
    static let slideCellMarginPresets: [(name: String, top: Double, side: Double)] =
        [("Normal", 3.6, 7.2), ("None", 0, 0), ("Narrow", 3.6, 3.6), ("Wide", 10.8, 10.8)]

    // MARK: Picture Format

    private func _pictureFormat(_ fluent: FluentThemeData, shape: Bool = false) -> [Widget] {
        let c = session.controller
        let s = session.summary
        if let i = s.imageIndex, let id = s.inlineImageID, let image = c.document.paragraphs[i].inlineImages[id] {
            let aspect = image.height / max(1, image.width)
            let size = Chrome.group("Size", fluent, [
                Chrome.rows([
                    Chrome.spinner("Width", image.width, fluent, step: 6) { v in
                        c.setInlineImageSize(in: i, id: id, width: v, height: c.pictureAspectLock ? v * aspect : image.height)
                    },
                    Chrome.vgap(2),
                    Chrome.spinner("Height", image.height, fluent, step: 6) { v in
                        c.setInlineImageSize(in: i, id: id, width: c.pictureAspectLock ? v / max(0.01, aspect) : image.width, height: v)
                    },
                ]),
                Chrome.gap(8),
                Chrome.rows([
                    Chrome.small(FluentSystemIcons.image, "Original Size", fluent, enabled: s.imageHasNatural) {
                        if let nw = image.naturalWidth, let nh = image.naturalHeight {
                            c.setInlineImageSize(in: i, id: id, width: nw, height: nh)
                        }
                    },
                    Chrome.small(FluentSystemIcons.zoomOut, "Half Size", fluent) {
                        c.setInlineImageSize(in: i, id: id, width: image.width / 2, height: image.height / 2)
                    },
                    // A row of the same column (a small button folds to its icon when the tab is tight), not a column of its own.
                    Chrome.small(FluentSystemIcons.lock, "Lock Aspect Ratio", fluent, checked: s.imageAspectLock) { [session] in session.onToggleAspectLock?() },
                ]),
            ])
            let turn = Chrome.group("Rotate", fluent, [
                Chrome.small(CupertinoIcons.rotate_right, "Rotate Right", fluent) { _ = c.rotatePicture(at: i, inline: id, quarters: 1) },
                Chrome.small(CupertinoIcons.rotate_left, "Rotate Left", fluent) { _ = c.rotatePicture(at: i, inline: id, quarters: -1) },
            ])
            let tools = Chrome.group("Adjust", fluent, [
                Chrome.rows([
                    Chrome.small(CupertinoIcons.chat_bubble_text, "Alt Text", fluent) { [session] in session.onPictureDialog?(.altText) },
                    Chrome.small(FluentSystemIcons.pageFit, "Crop", fluent) { [session] in session.onPictureDialog?(.crop) },
                ]),
                Chrome.gap(8),
                Chrome.rows([
                    Chrome.small(CupertinoIcons.photo_on_rectangle, "Change Picture", fluent) { [session] in session.onChangePicture?() },
                    Chrome.small(FluentSystemIcons.zoomOut, "Reset Picture", fluent) { c.resetPicture(at: i, inline: id) },
                ]),
            ])
            let remove = Chrome.group("Picture", fluent, [
                Chrome.big(FluentSystemIcons.delete, "Delete", fluent) { c.deleteForward() },
            ])
            // A shape In Line with Text gets the shape's tools (its fill, outline and words), not a picture's crop and file.
            if shape || image.outline != nil || image.textBox != nil {
                let alt = Chrome.group("Adjust", fluent, [
                    Chrome.small(CupertinoIcons.chat_bubble_text, "Alt Text", fluent) { [session] in session.onPictureDialog?(.altText) },
                ])
                var more: [Widget] = []
                if c.textBoxText(at: i, inline: id) != nil {
                    more.append(Chrome.group("Text Box", fluent, [
                        Chrome.big(FluentSystemIcons.textT, "Edit Text", fluent) { [session] in session.onPictureDialog?(.boxText) },
                    ]))
                }
                if image.outline != nil, image.sourceXML?.containsSubstring("<wps:wsp") == true {
                    more.append(Chrome.group("Shape Styles", fluent, [
                        _shapeColorMenu(FluentSystemIcons.highlight, "Shape Fill", c, i, fluent, outline: false, inline: id),
                        _shapeColorMenu(FluentSystemIcons.textColor, "Shape Outline", c, i, fluent, outline: true, inline: id),
                    ]))
                }
                // WordArt (a box whose text has a shape, `a:prstTxWarp`): Text Effects > Transform, the current shape ticked.
                if id == nil, let xml = image.sourceXML, let now = TextBoxInsert.wordArtTransform(xml) {
                    more.append(Chrome.group("WordArt Styles", fluent, [
                        Chrome.menu(Text("Transform"), Icon(FluentSystemIcons.textT, size: Chrome.iconSize,
                                                            color: fluent.resources.textFillColorPrimary), fluent,
                                    TextBoxInsert.wordArtTransforms.map { t in ((t.preset == now ? "✓ " : "") + t.name, {
                                        TextBoxInsert.transform(c, at: i, preset: t.preset)
                                    }) }),
                    ]))
                }
                if c.isInLine(at: i, inline: id) || c.pictureWrap(at: i, inline: id) != nil {
                    more.append(_wrapGroup(c, i, id, c.pictureWrap(at: i, inline: id), fluent))
                }
                return [size, turn] + more + [alt, Chrome.group("Shape", fluent, [
                    Chrome.big(FluentSystemIcons.delete, "Delete", fluent) { c.deleteForward() },
                ])]
            }
            if c.isInLine(at: i, inline: id) || c.pictureWrap(at: i, inline: id) != nil {
                return [size, turn, _wrapGroup(c, i, id, c.pictureWrap(at: i, inline: id), fluent), tools, remove]
            }
            return [size, turn, tools, remove]
        }
        guard let i = s.imageIndex, let image = c.document.paragraphs[i].image else { return [] }
        let aspect = image.height / max(1, image.width)
        let size = Chrome.group("Size", fluent, [
            Chrome.rows([
                Chrome.spinner("Width", image.width, fluent, step: 6) { v in
                    c.setImageSize(at: i, width: v, height: c.pictureAspectLock ? v * aspect : image.height)
                },
                Chrome.vgap(2),
                Chrome.spinner("Height", image.height, fluent, step: 6) { v in
                    c.setImageSize(at: i, width: c.pictureAspectLock ? v / max(0.01, aspect) : image.width, height: v)
                },
            ]),
            Chrome.gap(8),
            Chrome.rows([
                Chrome.small(FluentSystemIcons.pageFit, "Fit to Width", fluent) { [session] in
                    let w = session.pageSetup.contentWidth
                    c.setImageSize(at: i, width: w, height: w * aspect)
                },
                Chrome.small(FluentSystemIcons.image, "Original Size", fluent, enabled: s.imageHasNatural) {
                    if let nw = image.naturalWidth, let nh = image.naturalHeight {
                        c.setImageSize(at: i, width: nw, height: nh)
                    }
                },
                Chrome.small(FluentSystemIcons.zoomOut, "Half Size", fluent) {
                    c.setImageSize(at: i, width: image.width / 2, height: image.height / 2)
                },
                Chrome.small(FluentSystemIcons.lock, "Lock Aspect Ratio", fluent, checked: s.imageAspectLock) { [session] in session.onToggleAspectLock?() },
            ]),
        ])
        let arrange = Chrome.group("Arrange", fluent, [
            Chrome.big(FluentSystemIcons.alignLeft, "Left", fluent) { c.setAlignment(.left) },
            Chrome.big(FluentSystemIcons.alignCenter, "Center", fluent) { c.setAlignment(.center) },
            Chrome.big(FluentSystemIcons.alignRight, "Right", fluent) { c.setAlignment(.right) },
        ])
        let turn = Chrome.group("Rotate", fluent, [
            Chrome.small(CupertinoIcons.rotate_right, "Rotate Right", fluent) { _ = c.rotatePicture(at: i, quarters: 1) },
            Chrome.small(CupertinoIcons.rotate_left, "Rotate Left", fluent) { _ = c.rotatePicture(at: i, quarters: -1) },
        ])
        let tools = shape ? Chrome.group("Adjust", fluent, [
            Chrome.small(CupertinoIcons.chat_bubble_text, "Alt Text", fluent) { [session] in session.onPictureDialog?(.altText) },
        ]) : Chrome.group("Adjust", fluent, [
            Chrome.rows([
                Chrome.small(CupertinoIcons.chat_bubble_text, "Alt Text", fluent) { [session] in session.onPictureDialog?(.altText) },
                Chrome.small(FluentSystemIcons.pageFit, "Crop", fluent) { [session] in session.onPictureDialog?(.crop) },
            ]),
            Chrome.gap(8),
            Chrome.rows([
                Chrome.small(CupertinoIcons.photo_on_rectangle, "Change Picture", fluent) { [session] in session.onChangePicture?() },
                Chrome.small(FluentSystemIcons.zoomOut, "Reset Picture", fluent) { c.resetPicture(at: i) },
            ]),
        ])
        let remove = Chrome.group("Picture", fluent, [
            Chrome.big(FluentSystemIcons.delete, "Delete", fluent) { c.deleteForward() },
        ])
        // Layout Options: only a picture that floats has a wrap to choose and a place to nudge.
        var boxGroup: [Widget] = []
        if c.textBoxText(at: i) != nil {
            boxGroup.append(Chrome.group("Text Box", fluent, [
                Chrome.big(FluentSystemIcons.textT, "Edit Text", fluent) { [session] in session.onPictureDialog?(.boxText) },
            ]))
        }
        var styleGroup: [Widget] = []
        if c.document.paragraphs[i].image?.outline != nil, c.document.paragraphs[i].image?.sourceXML?.containsSubstring("<wps:wsp") == true {
            styleGroup.append(Chrome.group("Shape Styles", fluent, [
                _shapeColorMenu(FluentSystemIcons.highlight, "Shape Fill", c, i, fluent, outline: false),
                _shapeColorMenu(FluentSystemIcons.textColor, "Shape Outline", c, i, fluent, outline: true),
            ]))
        }
        var groupWidgets: [Widget] = []
        let picked = c.pickedShapeIndexes
        let pickedImages = picked.compactMap { c.document.paragraphs[$0].image }
        if picked.count >= 2, pickedImages.allSatisfy(ShapeGroups.isGroupable) {
            groupWidgets.append(Chrome.group("Group", fluent, [
                Chrome.big(FluentSystemIcons.shapes, "Group", fluent) { [session] in
                    if let g = ShapeGroups.group(pickedImages, number: TextBoxInsert.nextShapeNumber(in: c.document), parts: c.document.keptParts), c.replaceImageParagraphs(picked, with: [g]) {
                        session.onStatus?("Grouped \(picked.count) shapes")
                    }
                },
            ]))
        } else if let image = c.document.paragraphs[i].image, ShapeGroups.isGroup(image) {
            groupWidgets.append(Chrome.group("Group", fluent, [
                Chrome.big(FluentSystemIcons.shapes, "Ungroup", fluent) { [session] in
                    if let parts = ShapeGroups.ungroup(image, number: TextBoxInsert.nextShapeNumber(in: c.document), parts: c.document.keptParts), c.replaceImageParagraphs([i], with: parts) {
                        session.onStatus?("Ungrouped into \(parts.count) shapes")
                    }
                },
            ]))
        } else if picked.count < 2, let image = c.document.paragraphs[i].image, ShapeGroups.isGroupable(image) {
            groupWidgets.append(Chrome.group("Group", fluent, [
                // One shape picked: Group starts picking the others (a finger has no Shift), as Select Multiple does.
                Chrome.big(FluentSystemIcons.shapes, "Group", fluent) { [session] in
                    if !c.selectMultiple { c.setSelectMultiple(true) }
                    session.onStatus?("Tap the other shapes to group with this one")
                },
            ]))
        }
        if c.pictureWrap(at: i) != nil {
            // A finger has no Shift: while this is on, a tap on another floating shape picks it to group with this one.
            groupWidgets.append(Chrome.group("Select", fluent, [
                Chrome.small(FluentSystemIcons.check, "Select Multiple", fluent, checked: c.selectMultiple) { c.setSelectMultiple(!c.selectMultiple) },
            ]))
        }
        var floating: [Widget] = []
        if let wrap = c.pictureWrap(at: i) {
            floating.append(_wrapGroup(c, i, nil, wrap, fluent))
            floating.append(Chrome.group("Position", fluent, [
                Chrome.rows([
                    Chrome.small(CupertinoIcons.arrow_left, "Nudge Left", fluent) { _ = c.movePicture(at: i, dx: -6, dy: 0) },
                    Chrome.small(CupertinoIcons.arrow_right, "Nudge Right", fluent) { _ = c.movePicture(at: i, dx: 6, dy: 0) },
                ]),
                Chrome.gap(8),
                Chrome.rows([
                    Chrome.small(CupertinoIcons.arrow_up, "Nudge Up", fluent) { _ = c.movePicture(at: i, dx: 0, dy: -6) },
                    Chrome.small(CupertinoIcons.arrow_down, "Nudge Down", fluent) { _ = c.movePicture(at: i, dx: 0, dy: 6) },
                ]),
                Chrome.gap(8),
                Chrome.rows([
                    // Layout Options' pair: it rides with its paragraph, or stays put on the page as text moves.
                    Chrome.small(CupertinoIcons.text_alignleft, "Move with Text", fluent, checked: c.pictureMovesWithText(at: i) == true) {
                        _ = c.setPictureMovesWithText(at: i, true)
                    },
                    Chrome.small(CupertinoIcons.pin, "Fix Position on Page", fluent, checked: c.pictureMovesWithText(at: i) == false) {
                        _ = c.setPictureMovesWithText(at: i, false)
                    },
                ]),
                Chrome.gap(8),
                // Arrange's stack, as Word's pair of split menus: a step up or down through the floating objects on its side
                // of the text, or to the top or bottom.
                Chrome.rows([
                    Chrome.menuButton(CupertinoIcons.layers_fill, "Bring Forward", nil, fluent, items: [
                        MenuFlyoutItem(text: Text("Bring Forward"), onPressed: { _ = c.arrangePicture(at: i, .forward) }),
                        MenuFlyoutItem(text: Text("Bring to Front"), onPressed: { _ = c.arrangePicture(at: i, .front) }),
                    ]),
                    Chrome.menuButton(CupertinoIcons.layers, "Send Backward", nil, fluent, items: [
                        MenuFlyoutItem(text: Text("Send Backward"), onPressed: { _ = c.arrangePicture(at: i, .backward) }),
                        MenuFlyoutItem(text: Text("Send to Back"), onPressed: { _ = c.arrangePicture(at: i, .back) }),
                    ]),
                ]),
            ]))
        }
        if shape { return styleGroup + boxGroup + groupWidgets + floating + [size, turn, tools, remove] }
        return [size, arrange] + floating + groupWidgets + boxGroup + styleGroup + [turn, tools, remove]
    }

    /// Shape Fill / Shape Outline: the shared colour picker; a theme pick is written as a theme colour.
    /// Layout Options' wraps for the drawing at `i` (or its inline picture `id`): In Line with Text and the six wraps, the
    /// one it has now greyed. `wrap` is nil for one In Line with Text.
    private func _wrapGroup(_ c: RichDocumentController, _ i: Int, _ id: String?, _ wrap: PictureWrap?, _ fluent: FluentThemeData) -> Widget {
        func pick(_ w: PictureWrap) -> Widget {
            let glyph: IconData
            switch w {
            case .square: glyph = CupertinoIcons.rectangle_split_3x1
            case .tight: glyph = CupertinoIcons.square_grid_2x2
            case .through: glyph = CupertinoIcons.layers
            case .topAndBottom: glyph = CupertinoIcons.arrow_up_down
            case .behindText: glyph = CupertinoIcons.square_stack
            default: glyph = CupertinoIcons.rectangle_on_rectangle
            }
            return Chrome.small(glyph, w.title, fluent, enabled: w != wrap) { _ = c.setPictureWrap(at: i, inline: id, w) }
        }
        let inLine = Chrome.small(CupertinoIcons.text_alignleft, "In Line with Text", fluent, enabled: wrap != nil) { _ = c.setInLine(at: i, inline: id) }
        return Chrome.group("Wrap Text", fluent, [
            Chrome.rows([inLine, pick(.square), pick(.tight)]),
            Chrome.gap(8),
            Chrome.rows([pick(.through), pick(.topAndBottom), pick(.behindText)]),
            Chrome.gap(8),
            Chrome.rows([pick(.inFrontOfText)]),
        ])
    }

    private func _shapeColorMenu(_ icon: IconData, _ tip: String, _ c: RichDocumentController, _ i: Int,
                                 _ fluent: FluentThemeData, outline: Bool, inline id: String? = nil) -> Widget {
        Chrome.menuButton(icon, nil, tip, fluent, items: [
            ColorGridMenuItem(theme: ColorMath.officeTheme, recent: [], noneLabel: outline ? "No Outline" : "No Fill",
                              onChoose: { choice in
                guard let rgb = choice.resolved(theme: ColorMath.officeTheme) else { _ = outline ? c.setShapeOutline(at: i, inline: id, nil) : c.setShapeFill(at: i, inline: id, nil); return }
                let color = Color(0xFF00_0000 | Int64(rgb))
                var theme: (slot: Int, lumMod: Int, lumOff: Int)?
                if case .theme(let slot, let mod, let off) = choice { theme = (slot, mod, off) }
                _ = outline ? c.setShapeOutline(at: i, inline: id, color, theme: theme) : c.setShapeFill(at: i, inline: id, color, theme: theme)
            }, onMore: { [session] in session.onMoreColors?() }),
        ])
    }

    // MARK: Layout

    /// Layout > Line Numbers: None, Continuous, Restart Each Page, Restart Each Section, Suppress for Current Paragraph,
    /// Line Numbering Options…. A restart choice keeps the section's count-by, start and distance.
    static func lineNumberChoices(_ session: OfficeSession) -> [(String, () -> Void)] {
        func numbering(_ restart: LineNumbering.Restart?) -> () -> Void {
            { [session] in
                var p = session.sectionSetup()
                if let restart {
                    var n = p.lineNumbers ?? LineNumbering()
                    n.restart = restart
                    p.lineNumbers = n
                } else { p.lineNumbers = nil }
                session.onPageSetup?(p)
            }
        }
        return [("None", numbering(nil)), ("Continuous", numbering(.continuous)), ("Restart Each Page", numbering(.newPage)),
                ("Restart Each Section", numbering(.newSection)),
                ("Suppress for Current Paragraph", { [session] in session.controller.toggleSuppressLineNumbers() }),
                ("Line Numbering Options…", { [session] in session.onLineNumbersDialog?() })]
    }

    private func _layout(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        let setup = session.sectionSetup()
        func margins(_ name: String, _ v: Double, _ h: Double) -> (String, () -> Void) {
            (name, { [session] in
                var p = session.sectionSetup()
                p.marginTop = v; p.marginBottom = v; p.marginLeft = h; p.marginRight = h
                session.onPageSetup?(p)
            })
        }
        let customMargins: (String, () -> Void) = ("Custom Margins…", { [session] in session.onPageSetupDialog?() })
        let marginChoices = [margins("Normal (1\")", 72, 72), margins("Narrow (0.5\")", 36, 36),
                             margins("Moderate (1\" × 0.75\")", 72, 54), margins("Wide (1\" × 2\")", 72, 144), customMargins]
        let orientation: [(String, () -> Void)] = [
            ("Portrait", { [session] in if session.sectionSetup().isLandscape { session.onPageSetup?(session.sectionSetup().rotated()) } }),
            ("Landscape", { [session] in if !session.sectionSetup().isLandscape { session.onPageSetup?(session.sectionSetup().rotated()) } }),
        ]
        func paper(_ name: String, _ base: PageSetup) -> (String, () -> Void) {
            (name, { [session] in
                // Only the sheet changes: the section's margins, columns and text direction stay.
                var p = session.sectionSetup()
                let landscape = p.isLandscape
                p.width = landscape ? base.height : base.width; p.height = landscape ? base.width : base.height
                session.onPageSetup?(p)
            })
        }
        let sizes: [(String, () -> Void)] = [paper("Letter (8.5 × 11 in)", .letter), paper("A4 (210 × 297 mm)", .a4),
                     paper("Legal (8.5 × 14 in)", PageSetup(width: 612, height: 1008)),
                     ("More Paper Sizes…", { [session] in session.onPageSetupDialog?() })]
        let ps = c.currentParagraphStyle
        let pageSetup = Chrome.group("Page Setup", fluent, [
            Chrome.rows([
                Chrome.menu(Text("Margins"), Icon(FluentSystemIcons.margins, size: Chrome.iconSize,
                                                  color: fluent.resources.textFillColorPrimary), fluent, marginChoices),
                Chrome.vgap(2),
                Chrome.menu(Text(setup.isLandscape ? "Landscape" : "Portrait"),
                            Icon(FluentSystemIcons.orientation, size: Chrome.iconSize,
                                 color: fluent.resources.textFillColorPrimary), fluent, orientation),
            ]),
            Chrome.gap(),
            Chrome.rows([
                Chrome.menu(Text("Size"), Icon(FluentSystemIcons.onePage, size: Chrome.iconSize,
                                               color: fluent.resources.textFillColorPrimary), fluent, sizes),
                Chrome.vgap(2),
                Chrome.menu(Text(setup.columns > 1 ? "\(setup.columns) Columns" : "Columns"),
                            Icon(FluentSystemIcons.columns, size: Chrome.iconSize,
                                 color: fluent.resources.textFillColorPrimary), fluent,
                            [("One", { [session] in session.applyColumns(.one) }),
                             ("Two", { [session] in session.applyColumns(.two) }),
                             ("Three", { [session] in session.applyColumns(.three) }),
                             ("Left", { [session] in session.applyColumns(.left) }),
                             ("Right", { [session] in session.applyColumns(.right) }),
                             ("More Columns…", { [session] in session.onColumnsDialog?() })]),
            ]),
            Chrome.gap(),
            Chrome.rows([
                Chrome.menu(Text("Breaks"), Icon(FluentSystemIcons.pageBreak, size: Chrome.iconSize,
                                                 color: fluent.resources.textFillColorPrimary), fluent,
                            [("Page", { c.insertPageBreak() }),
                             ("Column", { c.insertColumnBreak() }),
                             ("Section: Next Page", { [session] in c.insertSectionBreak(.nextPage, lastSetup: session.pageSetup) }),
                             ("Section: Continuous", { [session] in c.insertSectionBreak(.continuous, lastSetup: session.pageSetup) }),
                             ("Section: Even Page", { [session] in c.insertSectionBreak(.evenPage, lastSetup: session.pageSetup) }),
                             ("Section: Odd Page", { [session] in c.insertSectionBreak(.oddPage, lastSetup: session.pageSetup) })]),
                Chrome.vgap(2),
                Chrome.menu(Text("Line Numbers"), Icon(FluentSystemIcons.numberList, size: Chrome.iconSize,
                                                       color: fluent.resources.textFillColorPrimary), fluent,
                            Self.lineNumberChoices(session), keyPrefix: "line-numbers"),
            ]),
        ])
        let paragraph = Chrome.group("Paragraph", fluent, [
            Chrome.rows([
                Chrome.spinner("Indent Left", ps.indentLeft, fluent, step: 18) { v in c.setIndents(left: v) },
                Chrome.vgap(2),
                Chrome.spinner("Indent Right", ps.indentRight, fluent, step: 18) { v in c.setIndents(right: v) },
            ]),
            Chrome.gap(8),
            Chrome.rows([
                Chrome.spinner("Space Before", ps.spaceBefore, fluent, step: 6) { v in c.setParagraphSpacing(before: v) },
                Chrome.vgap(2),
                Chrome.spinner("Space After", ps.spaceAfter, fluent, step: 6) { v in c.setParagraphSpacing(after: v) },
            ]),
        ])
        return [pageSetup, paragraph]
    }

    // MARK: Header & Footer

    /// W-HF-2: Word's Header & Footer tab, shown while the header and footer are open: the page numbers' format,
    /// the caret's section's different first page, the document's odd and even pages, Link to Previous for the
    /// section's header and footer, and how far they stand from the page's edges.
    func _headerFooter(_ fluent: FluentThemeData) -> [Widget] {
        let c = session.controller
        let options = c.pageOptions(sectionMark: c.sectionMark(containing: c.selection.focus.paragraph))
        func setOptions(_ change: @escaping (inout RichDocumentController.PageOptions) -> Void) -> () -> Void {
            { [session] in
                let c = session.controller
                var o = c.pageOptions(sectionMark: c.sectionMark(containing: c.selection.focus.paragraph))
                change(&o)
                c.changePageOptions(allSections: false, o, lastSetup: session.pageSetup)
            }
        }
        let formats: [(String, () -> Void)] = PageSetupValues.numberFormats.map { f in
            (f.label, setOptions { $0.pageNumberFormat = f.id == "decimal" && $0.pageNumberFormat == nil ? nil : f.id })
        }
        let numbers = Chrome.group("Header & Footer", fluent, [
            Chrome.menu(Text("Page Number"), Icon(FluentSystemIcons.numberList, size: Chrome.iconSize,
                                                  color: fluent.resources.textFillColorPrimary), fluent, formats, keyPrefix: "hf-fmt"),
        ])
        var navigation: [Widget] = []
        for (kind, label) in [(KeptHeaderFooter.Kind.header, "Link Header to Previous"), (.footer, "Link Footer to Previous")] {
            let linked = c.linkedToPrevious(kind: kind)
            navigation.append(linked == nil
                ? Text(label, style: fluent.typography.body?.copyWith(color: fluent.resources.textFillColorDisabled))
                : Chrome.textToggle(label, linked == true, fluent) { [session] in
                    let c = session.controller
                    if let now = c.linkedToPrevious(kind: kind) { c.setLinkToPrevious(!now, kind: kind) }
                })
            navigation.append(Chrome.vgap(2))
        }
        navigation.removeLast()
        let optionsGroup = Chrome.group("Options", fluent, [
            Chrome.rows([
                Chrome.textToggle("Different First Page", options.titlePage, fluent, action: setOptions { $0.titlePage.toggle() }),
                Chrome.vgap(2),
                Chrome.textToggle("Different Odd & Even Pages", options.evenAndOdd, fluent, action: setOptions { $0.evenAndOdd.toggle() }),
            ]),
        ])
        let setup = session.sectionSetup()
        let position = Chrome.group("Position", fluent, [
            Chrome.rows([
                Chrome.spinner("Header from Top", setup.headerDistance, fluent, step: 3) { [session] v in
                    var p = session.sectionSetup(); p.headerDistance = v; session.onPageSetup?(p)
                },
                Chrome.vgap(2),
                Chrome.spinner("Footer from Bottom", setup.footerDistance, fluent, step: 3) { [session] v in
                    var p = session.sectionSetup(); p.footerDistance = v; session.onPageSetup?(p)
                },
            ]),
        ])
        let close = Chrome.group("Close", fluent, [
            Chrome.big(FluentSystemIcons.close, "Close Header and Footer", fluent) { [session] in session.onCloseHeaderFooter?() },
        ])
        return [numbers, Chrome.group("Navigation", fluent, [Chrome.rows(navigation)]), optionsGroup, position, close]
    }

    // MARK: View

    private func _view(_ fluent: FluentThemeData) -> [Widget] {
        let views = Chrome.group("Views", fluent, [
            _viewTile(FluentSystemIcons.onePage, "Print Layout", session.viewMode == .printLayout, fluent) { [session] in session.onViewMode?(.printLayout) },
            _viewTile(FluentSystemIcons.document, "Web Layout", session.viewMode == .webLayout, fluent) { [session] in session.onViewMode?(.webLayout) },
            _viewTile(FluentSystemIcons.readMode, "Read Mode", session.viewMode == .readMode, fluent) { [session] in session.onViewMode?(.readMode) },
        ])
        let show = Chrome.group("Show", fluent, [
            Chrome.textToggle("Ruler", session.showRuler, fluent) { [session] in session.onToggleRuler?() },
            Chrome.gap(),
            Chrome.textToggle("Navigation Pane", session.showNavigation, fluent) { [session] in session.onToggleNavigation?() },
        ])
        let zoom = Chrome.group("Zoom", fluent, [
            Chrome.big(FluentSystemIcons.zoomIn, "Zoom In", fluent) { [session] in session.onZoom?(session.zoom + 0.1) },
            Chrome.big(FluentSystemIcons.zoomOut, "Zoom Out", fluent) { [session] in session.onZoom?(session.zoom - 0.1) },
            Chrome.big(FluentSystemIcons.pageFit, "100%", fluent) { [session] in session.onZoom?(1.0) },
        ])
        return [views, show, zoom]
    }

    private func _viewTile(_ icon: IconData, _ label: String, _ on: Bool, _ fluent: FluentThemeData,
                           action: @escaping () -> Void) -> Widget {
        Chrome.bigToggle(icon, label, on, fluent, action: action)
    }
}


extension Ribbon {
    /// W-CH-4: East Asian typography, in one menu beside the Font dialog: the Phonetic Guide (over the selected text), and
    /// the Asian Layout choices. Each item greys out where the selection cannot take it.
    /// Home > Font > Text Effects: Outline, Shadow, Reflection and Glow, each a submenu of presets with the current one ticked,
    /// and Clear All Text Effects. Each choice is one undo step on the selection (or on what is typed next).
    static func _textEffectsMenu(_ session: OfficeSession, _ fluent: FluentThemeData) -> Widget {
        let c = session.controller
        let style = c.currentCharStyle
        typealias T = TextEffects
        let outline = T.currentOutline(style)
        let glow = T.currentGlow(style)
        func attr(_ name: String, _ a: String) -> Int? { T.attribute(style, name, a).flatMap { Int($0) } }
        let shadowOn = T.element(style, T.shadowName) != nil
        let reflectionOn = T.element(style, T.reflectionName) != nil
        let weight = outline?.points ?? 0.75
        let fill = T.currentFill(style)
        let anyEffect = shadowOn || reflectionOn || glow != nil || outline != nil || fill != .none

        let outlineItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("No Outline"), onPressed: { c.setTextEffect(T.outlineName, to: nil) }, selected: outline == nil),
            MenuFlyoutSeparator(),
        ] + T.outlineColors.map { name, rgb in
            MenuFlyoutItem(text: Text(name), onPressed: { c.setTextEffect(T.outlineName, to: T.outline(rgb: rgb, points: weight)) }, selected: outline?.rgb == rgb)
        } + [
            MenuFlyoutSeparator(),
            MenuFlyoutSubItem(text: Text("Weight"), items: T.outlineWeights.map { w in
                MenuFlyoutItem(text: Text("\(w == w.rounded() ? String(Int(w)) : NumberFormat.fixed(w, decimals: 2)) pt"), onPressed: {
                    c.setTextEffect(T.outlineName, to: T.outline(rgb: outline?.rgb ?? "000000", points: w))
                }, selected: outline.map { abs($0.points - w) < 0.001 } ?? false)
            }),
        ]
        let shadowItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("No Shadow"), onPressed: { c.setTextEffect(T.shadowName, to: nil) }, selected: !shadowOn),
            MenuFlyoutSeparator(),
        ] + T.shadowPlacements.map { p in
            MenuFlyoutItem(text: Text("Offset: \(p.name)"), onPressed: { c.setTextEffect(T.shadowName, to: T.shadow(dir: p.dir, dist: p.dist)) },
                           selected: shadowOn && attr(T.shadowName, "w14:dir") == p.dir && attr(T.shadowName, "w14:dist") == p.dist)
        }
        let reflectionItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("No Reflection"), onPressed: { c.setTextEffect(T.reflectionName, to: nil) }, selected: !reflectionOn),
        ] + T.reflectionOffsets.map { o in
            MenuFlyoutSubItem(text: Text(o.name), items: T.reflectionSizes.map { z in
                MenuFlyoutItem(text: Text("\(z.name) Reflection"), onPressed: {
                    c.setTextEffect(T.reflectionName, to: T.reflection(startAlpha: z.startAlpha, endPos: z.endPos, dist: o.dist))
                }, selected: reflectionOn && attr(T.reflectionName, "w14:endPos") == z.endPos && attr(T.reflectionName, "w14:dist") == o.dist)
            })
        }
        let glowItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("No Glow"), onPressed: { c.setTextEffect(T.glowName, to: nil) }, selected: glow == nil),
            MenuFlyoutSeparator(),
        ] + T.glowColors.map { color in
            MenuFlyoutSubItem(text: Text(color.name), items: T.glowRadii.map { r in
                MenuFlyoutItem(text: Text("\(r) pt Glow"), onPressed: { c.setTextEffect(T.glowName, to: T.glow(rgb: color.rgb, points: r)) },
                               selected: glow.map { $0.rgb == color.rgb && $0.points == r } ?? false)
            })
        }
        let fillItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("Automatic"), onPressed: { c.setTextEffect(T.fillName, to: nil) }, selected: fill == .none),
            MenuFlyoutItem(text: Text("No Fill"), onPressed: { c.setTextEffect(T.fillName, to: T.noFill) }, selected: fill == .hollow),
            MenuFlyoutSeparator(),
            MenuFlyoutSubItem(text: Text("Solid Fill"), items: T.fillColors.map { name, rgb in
                MenuFlyoutItem(text: Text(name), onPressed: { c.setTextEffect(T.fillName, to: T.solidFill(rgb: rgb)) }, selected: fill == .solid(rgb))
            }),
            MenuFlyoutSubItem(text: Text("Gradient Fill"), items: T.gradientColors.map { color in
                MenuFlyoutSubItem(text: Text(color.name), items: T.gradientDirections.map { d in
                    MenuFlyoutItem(text: Text(d.name), onPressed: { c.setTextEffect(T.fillName, to: T.gradientFill(rgb: color.rgb, angle: d.angle)) },
                                   selected: fill == .gradient(angle: d.angle) && T.element(style, T.fillName)?.containsSubstring("w14:val=\"\(color.rgb)\"") == true)
                })
            }),
        ]
        return Chrome.menuButton(FluentSystemIcons.textEffects, nil, "Text Effects", fluent, items: [
            MenuFlyoutSubItem(text: Text("Fill"), items: fillItems),
            MenuFlyoutSubItem(text: Text("Outline"), items: outlineItems),
            MenuFlyoutSubItem(text: Text("Shadow"), items: shadowItems),
            MenuFlyoutSubItem(text: Text("Reflection"), items: reflectionItems),
            MenuFlyoutSubItem(text: Text("Glow"), items: glowItems),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Clear All Text Effects"), onPressed: anyEffect ? { c.clearTextEffects() } : nil),
        ])
    }

    static func _eastAsianMenu(_ session: OfficeSession, _ fluent: FluentThemeData) -> Widget {
        let c = session.controller
        let layout = c.eastAsianLayout
        let selected = !c.selection.isCollapsed
        let scale = Int(((c.currentCharStyle.horizontalScale ?? 1) * 100).rounded())
        // An icon, not a "文" label: on the web a CJK character in the
        // chrome makes every visitor download the CJK font at start-up.
        return Chrome.menuButton(FluentSystemIcons.textT, nil, "East Asian Typography", fluent, items: [
            MenuFlyoutItem(text: Text("Phonetic Guide…"), onPressed: c.phoneticBase == nil ? nil : { [session] in session.onPhoneticGuideDialog?() }),
            MenuFlyoutItem(text: Text("Enclose Characters…"), onPressed: c.enclosableText == nil ? nil : { [session] in session.onEncloseDialog?() }),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Two Lines in One"), onPressed: {
                let on = !c.eastAsianLayout.combine
                c.setEastAsianLayout { $0.combine = on }
            }, selected: layout.combine),
            MenuFlyoutItem(text: Text("Horizontal in Vertical"), onPressed: {
                let on = !c.eastAsianLayout.vertical
                c.setEastAsianLayout { $0.vertical = on; if !on { $0.compress = false } }
            }, selected: layout.vertical),
            MenuFlyoutItem(text: Text("Horizontal in Vertical, Fit in Line"), onPressed: {
                let on = !c.eastAsianLayout.compress
                c.setEastAsianLayout { $0.compress = on; if on { $0.vertical = true } }
            }, selected: layout.compress),
            MenuFlyoutSubItem(text: Text("Character Scale"), items: [200, 150, 100, 90, 80, 66, 50, 33].map { pct in
                MenuFlyoutItem(text: Text("\(pct)%"), onPressed: { c.setCharacterScale(Double(pct)) }, selected: scale == pct)
            }),
            MenuFlyoutItem(text: Text("Fit Text…"), onPressed: selected ? { [session] in session.onFitTextDialog?() } : nil),
        ])
    }
}
