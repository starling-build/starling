// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The ribbon's tabs for a deck: Home, Insert, Design, Transitions, Slide
// Show, Review, View. The Font and Paragraph groups are Writer's own,
// pointed at the text being edited.

import Flutter
import OfficeText
import FlutterSwiftBridge
import FluentSystemIcons
import Foundation

extension Ribbon {
    /// The groups for a Slides tab; nil hands the tab back to Writer's
    /// (Review is shared).
    func slidesGroups(_ fluent: FluentThemeData) -> [Widget]? {
        guard let deck = session.deck else { return nil }
        switch tab {
        case .home: return _slidesHome(deck, fluent)
        case .insert: return _slidesInsert(deck, fluent)
        case .design: return _design(deck, fluent)
        case .transitions: return _transitions(deck, fluent)
        case .slideShow: return _slideShowTab(deck, fluent)
        case .draw: return _drawTab(deck, fluent)
        case .view: return _slidesView(fluent)
        case .pictureFormat: return _slidePictureFormat(deck, fluent)
        case .shapeFormat: return _slideShapeFormat(deck, fluent)
        case .chartDesign: return _chartDesign(deck, fluent)
        case .smartArtDesign: return _smartArtDesign(deck, fluent)
        case .slideMaster: return _slideMasterTab(deck, fluent)
        case .tableDesign: return _slideTableDesign(deck, fluent)
        case .animations: return _animationsTab(deck, fluent)
        case .playback: return _playbackTab(deck, fluent)
        default: return nil
        }
    }

    private func _layoutItems(_ fluent: FluentThemeData, current: SlideLayoutKind?,
                              _ pick: @escaping (SlideLayoutKind) -> Void) -> [MenuFlyoutItemBase] {
        SlideLayoutKind.allCases.map { kind in
            MenuFlyoutItem(text: Text(kind.name),
                           leading: Icon(current == kind ? FluentSystemIcons.check : FluentSystemIcons.onePage,
                                         size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                           onPressed: { pick(kind) })
        }
    }

    /// What the Layout button offers: the deck's own layouts when it came from
    /// a file that carries some, else our seven.
    private func _slideLayoutItems(_ deck: DeckController, _ fluent: FluentThemeData) -> [MenuFlyoutItemBase] {
        let own = deck.fileLayouts
        guard !own.isEmpty else {
            return _layoutItems(fluent, current: deck.currentSlide.layout) { kind in deck.applyLayout(kind, to: deck.current) }
        }
        let currentPart = deck.currentSlide.layoutPart
        var items: [MenuFlyoutItemBase] = own.map { layout in
            MenuFlyoutItem(text: Padding(key: ValueKey("slides.layout.\(layout.index)"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Text(layout.name)),
                           leading: Icon(currentPart == layout.part ? FluentSystemIcons.check : FluentSystemIcons.onePage,
                                         size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                           onPressed: { deck.applyFileLayout(layout.part, to: deck.current) })
        }
        // Reset: the slide's placeholders go back to the layout's own place and look; the text stays.
        items.append(MenuFlyoutItem(text: Padding(key: ValueKey("slides.reset"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Text("Reset slide to its layout")),
                                    leading: Icon(FluentSystemIcons.undo, size: Chrome.iconSize,
                                                  color: fluent.resources.textFillColorPrimary),
                                    onPressed: currentPart == nil ? nil : { deck.applyFileLayout(currentPart!, to: deck.current) }))
        return items
    }

    private func _slidesGroup(_ deck: DeckController, _ fluent: FluentThemeData) -> Widget {
        Chrome.group("Slides", fluent, [
            Chrome.big(FluentSystemIcons.add, "New Slide", fluent) { deck.addSlide() },
            FlatButton(child: Chrome.chevron(fluent), tip: "New Slide layouts", width: 16, height: 58,
                       menu: _layoutItems(fluent, current: nil) { kind in deck.addSlide(kind) }),
            Chrome.gap(2),
            Chrome.rows([
                Chrome.row([
                    Chrome.menuButton(FluentSystemIcons.grid, "Layout", "Slide layout", fluent,
                                      items: _slideLayoutItems(deck, fluent)),
                    _sectionMenu(deck, fluent),
                ]),
                Chrome.small(FluentSystemIcons.copy, "Duplicate", fluent) { deck.duplicateSlide(deck.current) },
                Chrome.small(FluentSystemIcons.delete, "Delete", fluent, enabled: deck.slides.count > 1) {
                    deck.deleteSlide(deck.current)
                },
            ]),
        ])
    }

    private func _sectionMenu(_ deck: DeckController, _ fluent: FluentThemeData) -> Widget {
        let si = deck.sectionIndex(ofSlide: deck.current)
        func item(_ text: String, enabled: Bool = true, _ act: @escaping () -> Void) -> MenuFlyoutItemBase {
            MenuFlyoutItem(text: Text(text), onPressed: enabled ? act : nil)
        }
        let items: [MenuFlyoutItemBase] = [
            item("Add Section") { [session] in session.onSectionName?(false) },
            item("Rename Section", enabled: si != nil) { [session] in session.onSectionName?(true) },
            item("Remove Section", enabled: si != nil) { if let si { deck.removeSection(si) } },
            item("Remove Section & Slides", enabled: si != nil && deck.sections.count > 1) { if let si { deck.removeSectionAndSlides(si) } },
            item("Remove All Sections", enabled: !deck.sections.isEmpty) { deck.removeAllSections() },
            item("Collapse All", enabled: !deck.sections.isEmpty) { deck.setAllSectionsCollapsed(true) },
            item("Expand All", enabled: !deck.sections.isEmpty) { deck.setAllSectionsCollapsed(false) },
        ]
        return Chrome.menuButton(FluentSystemIcons.bulletList, nil, "Sections", fluent, items: items)
    }

    /// Slide Master: the layouts and placeholders of the open master, and the way out.
    private func _slideMasterTab(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        let role = deck.masterPage
        func ph(_ text: String, _ type: String) -> MenuFlyoutItemBase {
            MenuFlyoutItem(text: Text(text), onPressed: { deck.insertMasterPlaceholder(type) })
        }
        // Master Layout on a master: a present placeholder is ticked and greyed, a missing one can be put back.
        func masterPh(_ text: String, _ type: String) -> MenuFlyoutItemBase {
            let has = deck.masterHasPlaceholder(type)
            return MenuFlyoutItem(text: Text(text), leading: has ? Icon(FluentSystemIcons.check, size: Chrome.iconSize, color: fluent.resources.textFillColorDisabled) : nil,
                                  onPressed: has ? nil : { deck.restoreMasterPlaceholder(type) })
        }
        return [
            Chrome.group("Edit Master", fluent, [
                Chrome.big(FluentSystemIcons.documentAdd, "Insert Slide Master", fluent) { deck.insertSlideMaster() },
                Chrome.big(FluentSystemIcons.onePage, "Insert Layout", fluent) { deck.insertLayout() },
                Chrome.rows([
                    Chrome.small(FluentSystemIcons.textT, "Rename", fluent) { [session] in session.onLayoutName?() },
                    Chrome.small(FluentSystemIcons.copy, "Duplicate", fluent) { deck.duplicateLayout() },
                    Chrome.small(FluentSystemIcons.delete, "Delete", fluent) { deck.deleteLayout() },
                ]),
                Chrome.small(FluentSystemIcons.pin, "Preserve", fluent, checked: deck.masterPreserved) { deck.setMasterPreserve(!deck.masterPreserved) },
            ]),
            Chrome.group("Master Layout", fluent, [
                Chrome.menuButton(FluentSystemIcons.onePage, "Master Layout", "Master Layout", fluent, items: [
                    masterPh("Title", "title"), masterPh("Text", "body"), masterPh("Date", "dt"), masterPh("Slide number", "sldNum"), masterPh("Footer", "ftr"),
                ], enabled: role?.kind == .master),
                Chrome.menuButton(FluentSystemIcons.document, "Insert Placeholder", "Insert Placeholder", fluent, items: [
                    ph("Content", "obj"), ph("Content (Vertical)", "objVert"), ph("Text", "body"), ph("Text (Vertical)", "bodyVert"),
                    ph("Picture", "pic"), ph("Chart", "chart"), ph("Table", "tbl"), ph("SmartArt", "dgm"), ph("Media", "media"),
                    ph("Online Image", "clipArt"), ph("Title", "title"), ph("Date", "dt"), ph("Footer", "ftr"), ph("Slide Number", "sldNum"),
                ]),
                // A layout's own: the master always has its title and footers.
                Chrome.rows([
                    Chrome.small(FluentSystemIcons.textT, "Title", fluent, enabled: role?.kind == .layout, checked: deck.layoutHasTitle) {
                        deck.setLayoutTitle(!deck.layoutHasTitle)
                    },
                    Chrome.small(FluentSystemIcons.footer, "Footers", fluent, enabled: role?.kind == .layout, checked: deck.layoutHasFooters) {
                        deck.setLayoutFooters(!deck.layoutHasFooters)
                    },
                ]),
            ]),
            Chrome.group("Edit Theme", fluent, [
                Chrome.menuButton(FluentSystemIcons.paintBrush, "Themes", "Themes", fluent, items: DeckTheme.presets.map { t in
                    MenuFlyoutItem(text: Text(t.name), leading: deck.theme.name == t.name
                                   ? Icon(FluentSystemIcons.check, size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary) : nil,
                                   onPressed: { deck.applyTheme(t) })
                }),
            ]),
            Chrome.group("Background", fluent, [Chrome.rows([
                Chrome.row([
                    Chrome.menuButton(FluentSystemIcons.paintBrush, "Colors", "Theme colours", fluent, items: _colorSetItems(deck, fluent)),
                    Chrome.menuButton(FluentSystemIcons.textFont, "Fonts", "Theme fonts", fluent, items: _fontSetItems(deck, fluent)),
                ]),
                Chrome.menuButton(FluentSystemIcons.paintBrush, "Background Styles", "Background Styles", fluent, items: _backgroundItems(deck, fluent)),
                Chrome.small(FluentSystemIcons.image, "Hide Background Graphics", fluent, enabled: role?.kind == .layout,
                             checked: role?.kind == .layout && deck.currentSlide.hideMasterShapes) {
                    deck.setHideBackgroundGraphics(!deck.currentSlide.hideMasterShapes)
                },
            ])]),
            Chrome.group("Size", fluent, [_slideSizeMenu(deck, fluent)]),
            Chrome.group("Close", fluent, [
                Chrome.big(FluentSystemIcons.close, "Close Master View", fluent) { [session] in session.onMasterView?(false) },
            ]),
        ]
    }

    private func _slidesHome(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        let fp = fontAndParagraphGroups(fluent)
        let editing = Chrome.group("Editing", fluent, [Chrome.rows([
            Chrome.small(FluentSystemIcons.textT, "Select All", fluent) { [session] in
                if session.onShapeSelectAll?() == true { return }
                session.controller.selectAll()
            },
            Chrome.small(FluentSystemIcons.numberList, "Selection Pane", fluent) { [session] in session.onSelectionPane?() },
            // A finger has no Shift: while this is on, a tap adds a shape to the selection or takes it out.
            Chrome.small(FluentSystemIcons.check, "Select Multiple", fluent, checked: deck.selectMultiple) { deck.setSelectMultiple(!deck.selectMultiple) },
        ])])
        return [clipboardGroup(fluent), _slidesGroup(deck, fluent), fp[0], fp[1], _slideTextBoxGroup(deck, fluent), _drawingGroup(deck, fluent), editing]
    }

    private func _shapeItems(_ deck: DeckController, _ fluent: FluentThemeData) -> [MenuFlyoutItemBase] {
        [ShapeGridMenuItem(ink: fluent.resources.textFillColorPrimary, hover: fluent.resources.subtleFillColorSecondary,
                           recent: deck.recentShapes) { [session] preset in
            deck.useRecentShape(preset)
            session.onInsertShape?(preset)
        }]
    }

    /// Shapes, Arrange, Shape Fill and Shape Outline — PowerPoint's Drawing
    /// group, acting on the selected shapes.
    private func _drawingGroup(_ deck: DeckController, _ fluent: FluentThemeData) -> Widget {
        let arrange = _arrangeItems(deck)
        let palette = Self.shapeColors(deck.theme)
        return Chrome.group("Drawing", fluent, [Chrome.rows([
            Chrome.row([
                Chrome.menuButton(FluentSystemIcons.shapes, "Shapes", "Insert a shape", fluent, items: _shapeItems(deck, fluent)),
                Chrome.menuButton(FluentSystemIcons.grid, "Arrange", "Order and align", fluent, items: arrange),
            ]),
            Chrome.vgap(4),
            Chrome.row([
                _shapeColorMenu(FluentSystemIcons.paintBrush, "Shape Fill", deck, fluent, outline: false),
                _shapeColorMenu(FluentSystemIcons.edit, "Shape Outline", deck, fluent, outline: true),
            ]),
            Chrome.vgap(4),
            Chrome.row([
                Chrome.menuButton(FluentSystemIcons.textEffects, "Shape Effects", "Shadow, glow, reflection, soft edges, bevel",
                                  fluent, items: _effectItems(deck, fluent)),
                Chrome.small(FluentSystemIcons.textT, "Text Options", fluent) { [session] in session.onTextOptions?() },
            ]),
        ])])
    }

    /// Shape Format: PowerPoint's contextual tab for a selected shape, placeholder or text box (pictures get
    /// Picture Format). Its groups reuse the Drawing group's commands: Insert Shapes, Shape Styles,
    /// Accessibility, Arrange and Size.
    func _slideShapeFormat(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        let some = !deck.selection.isEmpty
        let first = deck.selection.first?.frame
        let rotate: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("Rotate Right 90°"), onPressed: some ? { deck.rotateSelection(by: 90) } : nil),
            MenuFlyoutItem(text: Text("Rotate Left 90°"), onPressed: some ? { deck.rotateSelection(by: -90) } : nil),
            MenuFlyoutItem(text: Text("Flip Vertical"), onPressed: some ? { deck.flipSelection(horizontal: false) } : nil),
            MenuFlyoutItem(text: Text("Flip Horizontal"), onPressed: some ? { deck.flipSelection(horizontal: true) } : nil),
        ]
        return [
            Chrome.group("Insert Shapes", fluent, [Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.shapes, "Shapes", "Insert a shape", fluent, items: _shapeItems(deck, fluent)),
            ])]),
            Chrome.group("Shape Styles", fluent, [Chrome.menuButton(FluentSystemIcons.paintBrush, "Quick Styles",
                                                                    "Theme Styles: a fill, outline and effect from the theme", fluent,
                                                                    items: [ShapeQuickStyleMenuItem(deck: deck, hover: fluent.resources.subtleFillColorSecondary)]),
                                                  Chrome.rows([
                Chrome.row([
                    _shapeColorMenu(FluentSystemIcons.paintBrush, "Shape Fill", deck, fluent, outline: false),
                    _shapeColorMenu(FluentSystemIcons.edit, "Shape Outline", deck, fluent, outline: true),
                ]),
                Chrome.vgap(4),
                Chrome.menuButton(FluentSystemIcons.textEffects, "Shape Effects", "Shadow, glow, reflection, soft edges, bevel",
                                  fluent, items: _effectItems(deck, fluent)),
            ])]),
            // WordArt Styles > Text Effects > Transform: the shape the selected text is drawn along.
            Chrome.group("WordArt Styles", fluent, [Chrome.menuButton(FluentSystemIcons.textT, "Transform",
                                                                      "Text Effects > Transform: bend the text into a shape", fluent,
                                                                      items: WordArtStyle.transforms.map { t in
                MenuFlyoutItem(text: Text((t.preset == (deck.selectedWarp ?? "textNoShape") ? "✓ " : "") + t.name),
                               onPressed: deck.selection.contains { $0.text != nil } ? { deck.setWarp(t.preset) } : nil)
            })]),
            Chrome.group("Accessibility", fluent, [
                Chrome.big(FluentSystemIcons.info, "Alt Text", fluent) { [session] in session.onAltText?() },
            ]),
            Chrome.group("Arrange", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.chevronUp, "Bring Forward", fluent) { deck.arrange(.forward) },
                Chrome.small(FluentSystemIcons.chevronDown, "Send Backward", fluent) { deck.arrange(.backward) },
                Chrome.row([
                    Chrome.menuButton(FluentSystemIcons.grid, "Align", "Order, align and distribute", fluent, items: _arrangeItems(deck)),
                    Chrome.menuButton(FluentSystemIcons.refresh, "Rotate", "Rotate or flip", fluent, items: rotate),
                ]),
            ])]),
            Chrome.group("Size", fluent, [Chrome.rows([
                Padding(key: ValueKey("shapeFormat.height"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                        child: Chrome.spinner("Height", first?.height ?? 0, fluent, step: 6) { v in deck.setSize(height: v) }),
                Chrome.vgap(2),
                Padding(key: ValueKey("shapeFormat.width"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                        child: Chrome.spinner("Width", first?.width ?? 0, fluent, step: 6) { v in deck.setSize(width: v) }),
                Chrome.vgap(2),
                Chrome.small(FluentSystemIcons.settings, "Format Shape…", fluent) { [session] in session.onFormatShape?() },
            ])]),
        ]
    }

    /// The Arrange menu: order, group, rotate, align and distribute the selected shapes.
    private func _arrangeItems(_ deck: DeckController) -> [MenuFlyoutItemBase] {
        let some = !deck.selection.isEmpty
        return [
            MenuFlyoutItem(text: Text("Bring to Front"), onPressed: some ? { deck.arrange(.front) } : nil),
            MenuFlyoutItem(text: Text("Send to Back"), onPressed: some ? { deck.arrange(.back) } : nil),
            MenuFlyoutItem(text: Text("Bring Forward"), onPressed: some ? { deck.arrange(.forward) } : nil),
            MenuFlyoutItem(text: Text("Send Backward"), onPressed: some ? { deck.arrange(.backward) } : nil),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Group"), onPressed: deck.canGroup ? { deck.groupSelection() } : nil),
            MenuFlyoutItem(text: Text("Ungroup"), onPressed: deck.canUngroup ? { deck.ungroupSelection() } : nil),
            MenuFlyoutItem(text: Text("Regroup"), onPressed: deck.canRegroup ? { deck.regroupSelection() } : nil),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Rotate Right 90°"), onPressed: some ? { deck.rotateSelection(by: 90) } : nil),
            MenuFlyoutItem(text: Text("Rotate Left 90°"), onPressed: some ? { deck.rotateSelection(by: -90) } : nil),
            MenuFlyoutItem(text: Text("Flip Vertical"), onPressed: some ? { deck.flipSelection(horizontal: false) } : nil),
            MenuFlyoutItem(text: Text("Flip Horizontal"), onPressed: some ? { deck.flipSelection(horizontal: true) } : nil),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Align Left"), onPressed: some ? { deck.align(.left) } : nil),
            MenuFlyoutItem(text: Text("Align Center"), onPressed: some ? { deck.align(.center) } : nil),
            MenuFlyoutItem(text: Text("Align Right"), onPressed: some ? { deck.align(.right) } : nil),
            MenuFlyoutItem(text: Text("Align Top"), onPressed: some ? { deck.align(.top) } : nil),
            MenuFlyoutItem(text: Text("Align Middle"), onPressed: some ? { deck.align(.middle) } : nil),
            MenuFlyoutItem(text: Text("Align Bottom"), onPressed: some ? { deck.align(.bottom) } : nil),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(key: ValueKey("arrange.distributeH"), text: Text("Distribute Horizontally"),
                           onPressed: deck.canDistribute ? { deck.distribute(horizontal: true) } : nil),
            MenuFlyoutItem(key: ValueKey("arrange.distributeV"), text: Text("Distribute Vertically"),
                           onPressed: deck.canDistribute ? { deck.distribute(horizontal: false) } : nil),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(key: ValueKey("arrange.toSlide"), text: Text((deck.alignsBySlide ? "✓ " : "") + "Align to Slide"),
                           onPressed: { deck.setAlignToSlide(true) }),
            MenuFlyoutItem(key: ValueKey("arrange.toSelection"), text: Text((deck.alignsBySlide ? "" : "✓ ") + "Align Selected Objects"),
                           onPressed: deck.selection.count > 1 ? { deck.setAlignToSlide(false) } : nil),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(key: ValueKey("arrange.reroute"), text: Text("Reroute Connectors"),
                           onPressed: deck.reroutableLines.isEmpty ? nil : { deck.rerouteConnectors() }),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Format Shape…"), onPressed: some ? { [session] in session.onFormatShape?() } : nil),
        ]
    }

    /// Shape Effects: PowerPoint's presets for shadow, glow, reflection, soft edges and bevel.
    private func _effectItems(_ deck: DeckController, _ fluent: FluentThemeData, threeD: Bool = true) -> [MenuFlyoutItemBase] {
        let some = !deck.selection.isEmpty
        func item(_ id: String, _ text: String, _ act: @escaping () -> Void) -> MenuFlyoutItem {
            MenuFlyoutItem(key: ValueKey(id), text: Text(text), onPressed: some ? act : nil)
        }
        let shadows: [MenuFlyoutItemBase] = [item("fx.shadow.none", "No Shadow") { deck.setShadow(nil) }]
            + ShapeEffectPresets.shadows.enumerated().map { i, sh in
                item("fx.shadow.\(i)", sh.name) { deck.setShadow(ShapeEffectPresets.shadow(angle: sh.angle)) } }
        let glows: [MenuFlyoutItemBase] = [item("fx.glow.none", "No Glow") { deck.setGlow(radius: nil, color: nil) }]
            + ShapeEffectPresets.glowSizes.map { size in
                MenuFlyoutSubItem(text: Text("Glow: \(Int(size)) point"), items: deck.theme.accents.prefix(6).enumerated().map { i, c in
                    item("fx.glow.\(Int(size)).\(i)", "Accent \(i + 1)") {
                        deck.setGlow(radius: size, color: ShapeEffectPresets.glowColor(c)) } })
            }
        let reflections: [MenuFlyoutItemBase] = [item("fx.reflection.none", "No Reflection") { deck.setReflection(nil) }]
            + ShapeEffectPresets.reflections.enumerated().map { i, r in
                item("fx.reflection.\(i)", r.name) {
                    deck.setReflection(ShapeEffectPresets.reflection(r)) } }
        let soft: [MenuFlyoutItemBase] = [item("fx.soft.none", "No Soft Edges") { deck.setSoftEdge(nil) }]
            + ShapeEffectPresets.softEdgeSizes.map { r in
                item("fx.soft.\(r)", "\(r == r.rounded() ? String(Int(r)) : String(r)) Point") { deck.setSoftEdge(r) } }
        let bevels: [MenuFlyoutItemBase] = [item("fx.bevel.none", "No Bevel") { deck.setBevel(nil) }]
            + ShapeEffectPresets.bevels.map { b in
                item("fx.bevel.\(b.preset)", b.name) { deck.setBevel(ShapeBevel(width: 6, height: 6, preset: b.preset)) } }
        // 3-D Rotation, grouped as PowerPoint's gallery is: no rotation, then parallel, perspective and oblique.
        let groups: [(String, (String) -> Bool)] = [
            ("Parallel", { $0.hasPrefix("isometric") }), ("Perspective", { $0.hasPrefix("perspective") }),
            ("Oblique", { $0.hasPrefix("oblique") }),
        ]
        let rotations: [MenuFlyoutItemBase] = [item("fx.rotation.orthographicFront", "No Rotation") { deck.setCamera("orthographicFront") }]
            + groups.map { name, test in
                MenuFlyoutSubItem(text: Text(name), items: Extrusion.rotationPresets.filter { test($0.0) }.map { prst, label in
                    item("fx.rotation.\(prst)", label) { deck.setCamera(prst) } })
            }
            + [MenuFlyoutSeparator(), item("fx.rotation.options", "3-D Rotation Options…") { [session] in session.onFormatShape3D?() }] as [MenuFlyoutItemBase]
        return [
            item("fx.clear", "No Effects") { deck.clearEffects() },
            MenuFlyoutSeparator(),
            MenuFlyoutSubItem(text: Text("Shadow"), items: shadows),
            MenuFlyoutSubItem(text: Text("Reflection"), items: reflections),
            MenuFlyoutSubItem(text: Text("Glow"), items: glows),
            MenuFlyoutSubItem(text: Text("Soft Edges"), items: soft),
        ] + (threeD ? [MenuFlyoutSubItem(text: Text("Bevel"), items: bevels),
                       MenuFlyoutSubItem(text: Text("3-D Rotation"), items: rotations)] : [])
    }

    /// The theme's accents first, then the neutrals and standard colours.
    static func shapeColors(_ theme: DeckTheme) -> [(String, Color)] {
        let names = ["Accent 1", "Accent 2", "Accent 3", "Accent 4", "Accent 5", "Accent 6"]
        return zip(names, theme.accents).map { ($0, $1) } + [
            ("White", Color(0xFFFFFFFF)), ("Light Gray", Color(0xFFD9D9D9)), ("Gray", Color(0xFF7F7F7F)),
            ("Black", Color(0xFF000000)), ("Red", Color(0xFFC00000)), ("Orange", Color(0xFFFFC000)),
            ("Green", Color(0xFF00B050)), ("Blue", Color(0xFF0070C0)), ("Purple", Color(0xFF7030A0)),
        ]
    }

    /// Shape Fill / Shape Outline: the shared colour picker in a drop-down.
    private func _shapeColorMenu(_ icon: IconData, _ tip: String, _ deck: DeckController, _ fluent: FluentThemeData,
                                 outline: Bool, arrows: Bool = true) -> Widget {
        var items: [MenuFlyoutItemBase] = [
            ColorGridMenuItem(theme: deck.theme.slots, recent: deck.recentShapeColors.list,
                              noneLabel: outline ? "No Outline" : "No Fill",
                              onChoose: { deck.applyShapeColor($0, outline: outline) },
                              onMore: { [session] in session.onMoreShapeColor?(outline) },
                              onEyedropper: { deck.eyedropperFor = outline }),
        ]
            func entry(_ id: String, _ label: String, _ run: @escaping () -> Void) -> MenuFlyoutItem {
                MenuFlyoutItem(text: Padding(key: ValueKey(id), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Text(label)),
                               onPressed: deck.selection.isEmpty ? nil : run)
            }
        if !outline {
            let ink = Color(Int64(deck.theme.slots[1]) | 0xFF00_0000)
            let patterns: [(String, String)] = [("Light upward diagonal", "ltUpDiag"), ("Wide upward diagonal", "wdUpDiag"),
                ("Horizontal lines", "ltHorz"), ("Vertical lines", "ltVert"), ("Grid", "smGrid"), ("Dotted grid", "dotGrid"),
                ("Checker board", "smCheck"), ("5 percent", "pct5"), ("25 percent", "pct25"), ("50 percent", "pct50")]
            items.append(entry("shape-fill-picture", "Picture…") { [session] in session.onShapeFillPicture?(false) })
            items.append(entry("shape-fill-texture", "Texture…") { [session] in session.onShapeFillPicture?(true) })
            items.append(MenuFlyoutSubItem(text: Text("Pattern"), items: patterns.map { name, preset in
                entry("shape-fill-pattern-\(preset)", name) { deck.setPatternFill(preset, foreground: ink, background: Color(0xFFFFFFFF)) }
            }))
        }
        if outline {
            let weights: [Double] = [0.25, 0.5, 0.75, 1, 1.5, 2.25, 3, 4.5, 6]
            items.append(MenuFlyoutSubItem(text: Text("Weight"), items: weights.map { w in
                entry("shape-weight-\(w)", "\(w) pt") { deck.setOutlineWidth(w) }
            }))
            items.append(MenuFlyoutSubItem(text: Text("Dashes"), items: FormatShapePaneState.dashStyles.map { dash, name in
                entry("shape-dash-\(dash ?? "solid")", name) { deck.setOutlineDash(dash) }
            }))
            let heads: [(String?, String)] = [(nil, "None"), ("triangle", "Arrow"), ("arrow", "Open arrow"), ("stealth", "Stealth arrow"),
                                              ("diamond", "Diamond"), ("oval", "Oval")]
            for (start, label) in arrows ? [(true, "Arrow start"), (false, "Arrow end")] : [] {
                items.append(MenuFlyoutSubItem(text: Text(label), items: heads.map { kind, name in
                    entry("shape-\(start ? "head" : "tail")-\(kind ?? "none")", name) { deck.setLineEnd(start: start, kind: kind) }
                }))
            }
        }
        return Chrome.menuButton(icon, nil, tip, fluent, items: items)
    }

    private func _slidesInsert(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        [
            _slidesGroup(deck, fluent),
            Chrome.group("Links", fluent, [
                Chrome.big(FluentSystemIcons.link, "Link", fluent) { [session] in session.onLink?() },
                Chrome.big(FluentSystemIcons.bolt, "Action", fluent, enabled: !deck.selection.isEmpty) { [session] in session.onAction?() },
            ]),
            Chrome.group("Accessibility", fluent, [
                Chrome.big(FluentSystemIcons.info, "Alt Text", fluent, enabled: !deck.selection.isEmpty) { [session] in session.onAltText?() },
            ]),
            Chrome.group("Text", fluent, [
                Chrome.big(FluentSystemIcons.textT, "Text Box", fluent) { [session] in session.onInsertTextBox?() },
                Chrome.big(FluentSystemIcons.header, "Header & Footer", fluent) { [session] in session.onHeaderFooter?() },
                // The gallery Word's Insert > WordArt has too (one model, `WordArtStyle`).
                Chrome.menuButton(FluentSystemIcons.textT, "WordArt", "Insert WordArt: text drawn with a fill, outline and effects", fluent,
                                  items: WordArtStyle.all.map { style in
                                      MenuFlyoutItem(text: Text(style.name), onPressed: { deck.addWordArt(style) })
                                  }),
            ]),
            Chrome.group("Tables", fluent, [
                FlatButton(child: Padding(padding: EdgeInsets(left: 6, top: 2, right: 6, bottom: 2),
                    child: Column(mainAxisAlignment: .center, crossAxisAlignment: .center, children: [
                        Icon(FluentSystemIcons.table, size: Chrome.bigIconSize, color: fluent.resources.textFillColorPrimary),
                        Chrome.vgap(4),
                        Text("Table", style: fluent.typography.caption),
                    ])), tip: "Insert a table", width: nil, height: Chrome.rowHeight * 2 + 6,
                    menu: [(2, 2), (3, 2), (3, 3), (4, 3), (4, 4), (5, 4), (6, 5)].map { r, c in
                        MenuFlyoutItem(text: Text("\(c) × \(r) table"), onPressed: { [session] in session.onInsertTable?(r, c) })
                    }),
            ]),
            Chrome.group("Symbols", fluent, [
                Chrome.big(FluentSystemIcons.textT, "Symbol", fluent) { [session] in session.onSymbolDialog?() },
            ]),
            Chrome.group("Images", fluent, [
                Chrome.big(FluentSystemIcons.image, "Pictures", fluent) { [session] in session.onInsertPicture?() },
            ]),
            Chrome.group("Media", fluent, [
                Chrome.big(FluentSystemIcons.video, "Video", fluent) { [session] in session.onInsertMedia?(true) },
                Chrome.big(FluentSystemIcons.music, "Audio", fluent) { [session] in session.onInsertMedia?(false) },
            ]),
            Chrome.group("Charts", fluent, [
                FlatButton(child: Padding(padding: EdgeInsets(left: 6, top: 2, right: 6, bottom: 2),
                    child: Column(mainAxisAlignment: .center, crossAxisAlignment: .center, children: [
                        Icon(FluentSystemIcons.chartColumn, size: Chrome.bigIconSize, color: fluent.resources.textFillColorPrimary),
                        Chrome.vgap(4),
                        Text("Chart", style: fluent.typography.caption),
                    ])), tip: "Insert a chart", width: nil, height: Chrome.rowHeight * 2 + 6,
                    menu: _chartTypeItems(fluent, current: nil) { [session] type in
                        deck.addChart(type)
                        session.onChartData?(true)
                    }),
            ]),
            Chrome.group("Illustrations", fluent, [
                FlatButton(child: Padding(padding: EdgeInsets(left: 6, top: 2, right: 6, bottom: 2),
                    child: Column(mainAxisAlignment: .center, crossAxisAlignment: .center, children: [
                        Icon(FluentSystemIcons.shapes, size: Chrome.bigIconSize, color: fluent.resources.textFillColorPrimary),
                        Chrome.vgap(4),
                        Text("Shapes", style: fluent.typography.caption),
                    ])), tip: "Insert a shape", width: nil, height: Chrome.rowHeight * 2 + 6, menu: _shapeItems(deck, fluent)),
                // SmartArt: a graphic from an outline, picked by layout; its own Design tab opens with it selected.
                FlatButton(child: Padding(padding: EdgeInsets(left: 6, top: 2, right: 6, bottom: 2),
                    child: Column(mainAxisAlignment: .center, crossAxisAlignment: .center, children: [
                        Icon(FluentSystemIcons.grid, size: Chrome.bigIconSize, color: fluent.resources.textFillColorPrimary),
                        Chrome.vgap(4),
                        Text("SmartArt", style: fluent.typography.caption),
                    ])), tip: "Insert a SmartArt graphic to show a list, process, cycle or hierarchy", width: nil,
                    height: Chrome.rowHeight * 2 + 6,
                    menu: SmartArtCatalog.layouts.map { layout in
                        MenuFlyoutItem(text: Text(layout.name), onPressed: { deck.addSmartArt(layout) })
                    }),
            ]),
        ]
    }

    /// A theme as a tile: its background, "Aa" in its heading font and
    /// colour, and its first accents as dots.
    private func _themeTile(_ t: DeckTheme, on: Bool, _ fluent: FluentThemeData, _ action: @escaping () -> Void) -> Widget {
        let dots: [Widget] = t.accents.prefix(4).map { c in
            Padding(padding: EdgeInsets(left: 1.5, top: 0, right: 1.5, bottom: 0), child: SizedBox(width: 7, height: 7, child: DecoratedBox(
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.all(Radius(circular: 3.5))),
                child: SizedBox(expand: ()))))
        }
        let face = DecoratedBox(
            decoration: BoxDecoration(color: t.background,
                                      border: Border.all(color: on ? fluent.accentColor.defaultBrushFor(fluent.brightness)
                                                                 : fluent.resources.controlStrokeColorDefault, width: on ? 2 : 1),
                                      borderRadius: BorderRadius.all(Radius(circular: 3))),
            child: SizedBox(width: 64, height: 40, child: Column(mainAxisAlignment: .center, crossAxisAlignment: .center, children: [
                Text("Aa", style: Flutter.TextStyle(color: t.text, fontSize: 15,
                                                    fontFamily: OfficeFonts.substitute(t.headingFont))),
                Chrome.vgap(2),
                Row(mainAxisSize: .min, children: dots),
            ])))
        return FlatButton(child: Column(mainAxisAlignment: .center, crossAxisAlignment: .center, children: [
            face, Chrome.vgap(3), Text(t.name, style: fluent.typography.caption),
        ]), tip: "\(t.name) theme", checked: false, width: 76, height: OfficeAppearance.rowHeight(Chrome.rowHeight * 2 + 6), action: action)
    }

    /// Design > Variants > Colors: each colour set as its eight-colour strip and name, the deck's own ticked.
    private func _colorSetItems(_ deck: DeckController, _ fluent: FluentThemeData) -> [MenuFlyoutItemBase] {
        ThemeColorSet.builtIn.map { set in
            let strip = Row(mainAxisSize: .min, children: set.swatches.prefix(8).map { v in
                Padding(padding: EdgeInsets(left: 0, top: 0, right: 1, bottom: 0),
                        child: Chrome.swatch(Color(0xFF00_0000 | Int64(v)), fluent)) as Widget
            })
            let on = deck.theme.colorSetName == set.name
            return MenuFlyoutItem(text: Row(mainAxisSize: .min, children: [
                strip, SizedBox(width: 8, height: 0, child: nil), Text(set.name, style: Flutter.TextStyle(fontWeight: on ? .w600 : .normal)),
            ]), onPressed: { deck.applyColorSet(set) })
        }
    }

    /// Design > Variants > Fonts: each font set as its heading and body faces, set in themselves.
    private func _fontSetItems(_ deck: DeckController, _ fluent: FluentThemeData) -> [MenuFlyoutItemBase] {
        ThemeFontSet.builtIn.map { set in
            let on = deck.theme.fontSetName == set.name
            return MenuFlyoutItem(text: Column(crossAxisAlignment: .start, children: [
                Text(set.name, style: Flutter.TextStyle(fontWeight: on ? .w600 : .normal)),
                Text(set.heading, style: Flutter.TextStyle(fontSize: 15, fontFamily: OfficeFonts.substitute(set.heading))),
                Text(set.body, style: Flutter.TextStyle(fontSize: 11, fontFamily: OfficeFonts.substitute(set.body))),
            ]), onPressed: { deck.applyFontSet(set) })
        }
    }

    /// Design > Format Background's menu (and Slide Master > Background Styles).
    private func _backgroundItems(_ deck: DeckController, _ fluent: FluentThemeData) -> [MenuFlyoutItemBase] {
        let palette = Self.shapeColors(deck.theme)
        var background: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("Format Background…"), onPressed: { [session] in session.onFormatBackground?() }),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Theme Background"), onPressed: { deck.setBackground(nil) }),
            MenuFlyoutSeparator(),
        ]
        for (name, color) in palette {
            background.append(MenuFlyoutItem(text: Text(name), leading: Chrome.swatch(color, fluent),
                                             onPressed: { deck.setBackground(SlideFill(color: color)) }))
        }
        let a = deck.theme.accents
        background += [
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Gradient: Light"), onPressed: {
                deck.setBackground(SlideFill(color: Color(0xFFFFFFFF), stops: [
                    .init(position: 0, color: Color(0xFFFFFFFF)), .init(position: 1, color: Color(0xFFE6ECF2))], angle: 90))
            }),
            MenuFlyoutItem(text: Text("Gradient: Accent"), onPressed: {
                deck.setBackground(SlideFill(color: a[0], stops: [
                    .init(position: 0, color: a[0]), .init(position: 1, color: DeckController.darker(a[0]))], angle: 90))
            }),
            MenuFlyoutItem(text: Text("Picture…"), onPressed: { [session] in session.onBackgroundPicture?() }),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("Apply to All Slides"), onPressed: {
                deck.setBackground(deck.currentSlide.background, all: true)
            }),
        ]
        return background
    }

    /// Design > Slide Size (and Slide Master > Slide Size).
    private func _slideSizeMenu(_ deck: DeckController, _ fluent: FluentThemeData) -> Widget {
        let wide = abs(deck.slideSize.width / deck.slideSize.height - 16.0 / 9.0) < 0.01
        return Chrome.menuButton(FluentSystemIcons.pageFit, "Slide Size", "Slide Size", fluent, items: [
            MenuFlyoutItem(text: Text("Standard (4:3)"),
                           leading: Icon(wide ? FluentSystemIcons.onePage : FluentSystemIcons.check,
                                         size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                           onPressed: { [session] in session.onSlideSize?(Size(720, 540)) }),
            MenuFlyoutItem(text: Text("Widescreen (16:9)"),
                           leading: Icon(wide ? FluentSystemIcons.check : FluentSystemIcons.onePage,
                                         size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                           onPressed: { [session] in session.onSlideSize?(Size(960, 540)) }),
            MenuFlyoutItem(text: Text("Custom Slide Size…"), onPressed: { [session] in session.onSlideSize?(nil) }),
        ])
    }

    private func _design(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        let background = _backgroundItems(deck, fluent)
        return [
            Chrome.group("Themes", fluent, DeckTheme.presets.map { t in
                _themeTile(t, on: deck.theme.name == t.name, fluent) { deck.applyTheme(t) }
            }),
            Chrome.group("Variants", fluent, [Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.paintBrush, "Colors", "Theme colours", fluent, items: _colorSetItems(deck, fluent)),
                Chrome.menuButton(FluentSystemIcons.textFont, "Fonts", "Theme fonts", fluent, items: _fontSetItems(deck, fluent)),
            ])]),
            Chrome.group("Customize", fluent, [Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.paintBrush, "Format Background", "Slide background", fluent, items: background),
            ])]),
            Chrome.group("Size", fluent, [
                _slideSizeMenu(deck, fluent),
            ]),
        ]
    }

    private func _transitions(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        let t = deck.currentSlide.transition
        let icons: [SlideTransition.Kind: IconData] = [
            .none: FluentSystemIcons.close, .fade: FluentSystemIcons.brightness, .push: FluentSystemIcons.forward,
            .wipe: FluentSystemIcons.textClearFormatting, .cover: FluentSystemIcons.onePage, .pull: FluentSystemIcons.onePage,
            .split: FluentSystemIcons.columns, .zoom: FluentSystemIcons.zoomIn, .cut: FluentSystemIcons.cut,
            .dissolve: FluentSystemIcons.grid, .randomBars: FluentSystemIcons.lineSpacing, .blinds: FluentSystemIcons.alignJustify,
            .checkerboard: FluentSystemIcons.table, .comb: FluentSystemIcons.columns, .strips: FluentSystemIcons.textClearFormatting,
            .shape: FluentSystemIcons.shapes, .wheel: FluentSystemIcons.clock, .newsflash: FluentSystemIcons.refresh,
            .wedge: FluentSystemIcons.chartPie, .random: FluentSystemIcons.grid,
        ]
        // PowerPoint's gallery: the subtle ones on the ribbon, the exciting ones under More.
        let subtle: [SlideTransition.Kind] = [.none, .fade, .push, .wipe, .split, .cut, .randomBars, .shape, .pull, .cover]
        let exciting = SlideTransition.Kind.allCases.filter { !subtle.contains($0) }
        let ink = fluent.resources.textFillColorPrimary
        let kinds: [Widget] = subtle.map { kind in
            Chrome.bigToggle(icons[kind] ?? FluentSystemIcons.onePage, SlideTransition(kind: kind).name,
                             t.kind == kind && t.raw == nil, fluent) { deck.setTransition(kind) }
        } + [Chrome.menuButton(FluentSystemIcons.moreHorizontal, "More", "Exciting transitions", fluent, items: exciting.map { kind in
            MenuFlyoutItem(text: Text(SlideTransition(kind: kind).name),
                           leading: Icon(t.kind == kind && t.raw == nil ? FluentSystemIcons.check : icons[kind] ?? FluentSystemIcons.onePage,
                                         size: Chrome.iconSize, color: ink),
                           onPressed: { deck.setTransition(kind) })
        })]
        func option(_ name: String, _ on: Bool, _ act: @escaping () -> Void) -> MenuFlyoutItem {
            MenuFlyoutItem(text: Text(name),
                           leading: Icon(on ? FluentSystemIcons.check : FluentSystemIcons.forward, size: Chrome.iconSize,
                                         color: ink),
                           onPressed: act)
        }
        let directions: [(String, SlideTransition.Direction)] = [
            ("From Right", .left), ("From Left", .right), ("From Bottom", .up), ("From Top", .down),
        ]
        var options: [MenuFlyoutItemBase] = []
        switch t.kind {
        case .push, .wipe, .cover, .pull:
            options = directions.map { name, dir in option(name, t.direction == dir) { deck.setTransition(direction: dir) } }
        case .split:
            options = [option("Vertical In", t.vertical && t.inward) { deck.setTransition(vertical: true, inward: true) },
                       option("Vertical Out", t.vertical && !t.inward) { deck.setTransition(vertical: true, inward: false) },
                       option("Horizontal In", !t.vertical && t.inward) { deck.setTransition(vertical: false, inward: true) },
                       option("Horizontal Out", !t.vertical && !t.inward) { deck.setTransition(vertical: false, inward: false) }]
        case .zoom:
            options = [option("In", t.zoomIn) { deck.setTransition(zoomIn: true) },
                       option("Out", !t.zoomIn) { deck.setTransition(zoomIn: false) }]
        case .fade, .cut:
            options = [option(t.kind == .fade ? "Smoothly" : "Cut", !t.throughBlack) { deck.editTransition { $0.throughBlack = false } },
                       option("Through Black", t.throughBlack) { deck.editTransition { $0.throughBlack = true } }]
        case .randomBars, .blinds, .checkerboard, .comb:
            options = [option("Vertical", t.vertical) { deck.setTransition(vertical: true) },
                       option("Horizontal", !t.vertical) { deck.setTransition(vertical: false) }]
        case .strips:
            let corners: [(String, SlideTransition.Corner)] = [("Left Down", .leftDown), ("Left Up", .leftUp),
                                                                ("Right Down", .rightDown), ("Right Up", .rightUp)]
            options = corners.map { name, c in option(name, t.corner == c) { deck.editTransition { $0.corner = c } } }
        case .shape:
            options = SlideTransition.Outline.allCases.map { o in
                option(o.rawValue.prefix(1).uppercased() + o.rawValue.dropFirst(), t.outline == o) { deck.editTransition { $0.outline = o } }
            }
        case .wheel:
            options = [1, 2, 3, 4, 8].map { n in
                option(n == 1 ? "1 Spoke" : "\(n) Spokes", t.spokes == n) { deck.editTransition { $0.spokes = n } }
            }
        case .none, .dissolve, .newsflash, .wedge, .random:
            options = []
        }
        // Sound: none, stop the one playing, or a sound file (looped until the next sound when chosen).
        let sounds: [MenuFlyoutItemBase] = [
            option("[No Sound]", t.sound == nil && !t.stopSound) {
                deck.editTransition(effect: false) { $0.sound = nil; $0.stopSound = false; $0.loopSound = false }
            },
            option("[Stop Previous Sound]", t.stopSound) {
                deck.editTransition(effect: false) { $0.sound = nil; $0.stopSound = true; $0.loopSound = false }
            },
        ] + (t.sound.map { s in [option(s.name, true) {}] as [MenuFlyoutItemBase] } ?? []) + [
            option("Other Sound...", false) { [session] in session.onTransitionSound?() },
            MenuFlyoutSeparator(),
            option("Loop Until Next Sound", t.loopSound) { deck.editTransition(effect: false) { $0.loopSound.toggle() } },
        ]
        let after = t.advanceAfter
        return [
            Chrome.group("Transition to This Slide", fluent, kinds + [
                Chrome.gap(4),
                Chrome.rows([Chrome.menuButton(FluentSystemIcons.settings, "Effect Options", "Effect Options", fluent, items: options,
                                                 enabled: !options.isEmpty)]),
            ]),
            Chrome.group("Timing", fluent, [Chrome.rows([
                // Stepped in hundredths of a second, shown in seconds like the
                // Animations tab's ("0.5 s", not "50 cs").
                Chrome.spinner("Duration", t.duration * 100, fluent, step: 25, minimum: 10,
                               shown: ChartPainter.label(t.duration, percent: false) + " s") { v in
                    deck.setTransition(duration: v / 100)
                },
                Chrome.menuButton(FluentSystemIcons.volume, "Sound", "Sound: \(t.sound?.name ?? (t.stopSound ? "[Stop Previous Sound]" : "[No Sound]"))",
                                  fluent, items: sounds),
                Chrome.small(FluentSystemIcons.copy, "Apply To All", fluent) { deck.setTransition(all: true) },
            ])]),
            Chrome.group("Advance Slide", fluent, [Chrome.rows([
                Chrome.small(t.advanceOnClick ? FluentSystemIcons.check : FluentSystemIcons.close, "On Mouse Click", fluent) {
                    deck.setTransition(advanceOnClick: !t.advanceOnClick)
                },
                Chrome.small(after != nil ? FluentSystemIcons.check : FluentSystemIcons.close, "After", fluent) {
                    deck.setTransition(advanceAfter: .some(after == nil ? 5 : nil))
                },
                Chrome.spinner("Seconds", after ?? 0, fluent, step: 1, unit: "s", minimum: 0,
                               shown: after == nil ? "Off" : ChartPainter.label(after!, percent: false) + " s") { v in
                    deck.setTransition(advanceAfter: .some(v))
                },
            ])]),
        ]
    }

    /// The Draw tab: a pen, a highlighter and an eraser for the slide, in colours and weights, with a finger or the Pencil.
    /// A tool pressed again is put down, and so is every tool on leaving the tab; what was drawn stays as shapes on the slide.
    private func _drawTab(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        func tool(_ icon: IconData, _ label: String, _ t: DrawTool) -> Widget {
            Chrome.bigToggle(icon, label, deck.drawTool == t, fluent) { [deck] in deck.setDrawTool(deck.drawTool == t ? nil : t) }
        }
        let inking = deck.drawTool == .pen || deck.drawTool == .highlighter
        let swatches: [Widget] = DrawPalette.colors.map { (name, color) in
            let on = inking && DrawPalette.opaque(deck.drawColor) == color
            return SizedBox(key: ValueKey("draw.color.\(name)"), width: 32, height: 32, child: FlatButton(
                child: Chrome.swatch(color, fluent), tip: name, checked: on, isToggle: true, width: 32, height: 32) { [deck] in
                    deck.setDrawColor(color)
                    if deck.drawTool == nil || deck.drawTool == .eraser { deck.setDrawTool(.pen) }
                })
        }
        return [
            Chrome.group("Tools", fluent, [
                tool(FluentSystemIcons.edit, "Pen", .pen),
                tool(FluentSystemIcons.highlight, "Highlighter", .highlighter),
                tool(FluentSystemIcons.textClearFormatting, "Eraser", .eraser),
            ]),
            Chrome.group("Colour and Weight", fluent, [
                Chrome.rows([Chrome.row(Array(swatches.prefix(4))), Chrome.row(Array(swatches.dropFirst(4)))]),
                Chrome.rows([
                    Chrome.spinner("Weight", deck.drawWeight, fluent, step: 0.5, unit: "pt", minimum: 0.25) { [deck] in deck.setDrawWeight($0) },
                ]),
            ]),
            Chrome.group("Ink", fluent, [
                Chrome.rows([
                    Chrome.textToggle("Draw with Touch", deck.drawWithTouch, fluent) { [deck] in deck.setDrawWithTouch(!deck.drawWithTouch) },
                    Chrome.small(FluentSystemIcons.delete, "Clear Slide Ink", fluent, enabled: deck.hasInkOnSlide) { [deck] in deck.clearInk() },
                ]),
            ]),
        ]
    }

    private func _slideShowTab(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        [
            Chrome.group("Start Slide Show", fluent, [
                Chrome.big(FluentSystemIcons.desktop, "From Beginning", fluent) { [session] in session.onSlideShow?(false) },
                Chrome.big(FluentSystemIcons.window, "From Current Slide", fluent) { [session] in session.onSlideShow?(true) },
                Chrome.big(FluentSystemIcons.laptop, "Presenter View", fluent) { [session] in session.onPresenterView?() },
                Chrome.big(FluentSystemIcons.bulletList, "Custom Slide Show", fluent) { [session] in session.onCustomShows?() },
            ]),
            Chrome.group("Set Up", fluent, [
                Chrome.big(FluentSystemIcons.settings, "Set Up Slide Show", fluent) { [session] in session.onSetUpShow?() },
                Chrome.big(deck.currentSlide.hidden ? FluentSystemIcons.check : FluentSystemIcons.pinOff,
                           "Hide Slide", fluent) { [deck] in deck.toggleHidden(deck.current) },
                Chrome.big(FluentSystemIcons.clock, "Rehearse Timings", fluent) { [session] in session.onRehearse?() },
            ]),
        ]
    }

    /// PowerPoint's Animations tab, for entrances: preview, the gallery,
    /// Playback: PowerPoint's contextual tab for a selected sound or video. Every setting lands in the slide's
    /// timing as PowerPoint writes it (MediaTiming); trim and fade in the clip's `p14:media`.
    private func _playbackTab(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        guard let p = deck.selectedPlayback else { return [] }
        let ink = fluent.resources.textFillColorPrimary
        let video = deck.selection.first { $0.media != nil }?.media?.isVideo ?? false
        func tick(_ on: Bool) -> Widget? { on ? Icon(FluentSystemIcons.check, size: Chrome.iconSize, color: ink) : nil }
        func seconds(_ ms: Int) -> String { ChartPainter.label(Double(ms) / 1000, percent: false) + " s" }
        func ms(_ label: String, _ value: Int, _ set: @escaping (inout MediaPlayback, Int) -> Void) -> Widget {
            Chrome.spinner(label, Double(value) / 1000, fluent, step: 0.25, unit: "s", shown: seconds(value)) { v in
                deck.setPlayback { set(&$0, Int((v * 1000).rounded())) }
            }
        }
        let volumes: [(String, Int?)] = [("Low", 25000), ("Medium", 50000), ("High", 100000), ("Mute", nil)]
        let level = p.mute ? "Mute" : (volumes.min { abs(($0.1 ?? 0) - p.volume) < abs(($1.1 ?? 0) - p.volume) }?.0 ?? "Medium")
        return [
            Chrome.group("Preview", fluent, [
                Chrome.big(FluentSystemIcons.video, "Play", fluent) { [session] in session.onPlayMedia?() },
            ]),
            Chrome.group("Editing", fluent, [Chrome.rows([
                ms("Trim start", p.trimStart) { $0.trimStart = $1 },
                ms("Trim end", p.trimEnd) { $0.trimEnd = $1 },
            ]), Chrome.rows([
                ms("Fade In", p.fadeIn) { $0.fadeIn = $1 },
                ms("Fade Out", p.fadeOut) { $0.fadeOut = $1 },
            ])]),
            Chrome.group(video ? "Video Options" : "Audio Options", fluent, [Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.volume, "Volume: \(level)", "How loud the clip plays", fluent,
                                  items: volumes.map { v in
                                      MenuFlyoutItem(text: Text(v.0), leading: tick(v.0 == level), onPressed: {
                                          deck.setPlayback { if let n = v.1 { $0.volume = n; $0.mute = false } else { $0.mute = true } }
                                      })
                                  }),
                Chrome.menuButton(FluentSystemIcons.clock, "Start: \(p.start.label)", "When the clip plays in the slide show", fluent,
                                  items: MediaPlayback.Start.allCases.map { st in
                                      MenuFlyoutItem(text: Text(st.label), leading: tick(st == p.start), onPressed: { deck.setPlayback { $0.start = st } })
                                  }),
            ]), Chrome.rows([
                Chrome.small(FluentSystemIcons.mute, "Hide While Not Playing", fluent, checked: p.hideWhenStopped) {
                    deck.setPlayback { $0.hideWhenStopped.toggle() }
                },
                Chrome.small(FluentSystemIcons.refresh, "Loop until Stopped", fluent, checked: p.loop) {
                    deck.setPlayback { $0.loop.toggle() }
                },
                Chrome.small(FluentSystemIcons.undo, "Rewind after Playing", fluent, checked: p.rewind) {
                    deck.setPlayback { $0.rewind.toggle() }
                },
            ] + (video ? [] : [
                Chrome.small(FluentSystemIcons.forward, "Play Across Slides", fluent, checked: p.acrossSlides) {
                    deck.setPlayback { $0.acrossSlides.toggle() }
                },
            ]))]),
        ]
    }

    /// effect options, timing, the pane and order.
    private func _animationsTab(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        let selected = deck.selectedAnimations
        let first = selected.first
        let ink = fluent.resources.textFillColorPrimary
        let preview = Chrome.group("Preview", fluent, [
            Chrome.big(FluentSystemIcons.readMode, "Preview", fluent) { [session] in session.onSlideShow?(true) },
        ])
        guard deck.canAnimate else {
            return [preview, Chrome.group("Animation", fluent, [
                Padding(padding: EdgeInsets(left: 8, top: 0, right: 8, bottom: 0), child: SizedBox(width: 260, height: nil, child: Text(
                    "This slide's animations come from the file and are kept as they are — this app does not edit them.",
                    style: fluent.typography.caption))),
            ])]
        }
        func effectIcon(_ e: ShapeAnimation.Effect?) -> IconData {
            switch e {
            case nil: return FluentSystemIcons.close
            case .appear?: return FluentSystemIcons.bolt
            case .fade?: return FluentSystemIcons.brightness
            case .flyIn?: return FluentSystemIcons.up
            case .wipe?: return FluentSystemIcons.paintBrush
            case .zoom?: return FluentSystemIcons.zoomIn
            case .pulse?: return FluentSystemIcons.favorite
            case .spin?: return FluentSystemIcons.refresh
            case .growShrink?: return FluentSystemIcons.pageFit
            case .teeter?: return FluentSystemIcons.restart
            case .transparency?: return FluentSystemIcons.highlight
            case .disappear?: return FluentSystemIcons.cut
            case .fadeOut?: return FluentSystemIcons.moon
            case .flyOut?: return FluentSystemIcons.chevronDown
            case .wipeOut?: return FluentSystemIcons.textClearFormatting
            case .zoomOut?: return FluentSystemIcons.zoomOut
            case .lines?: return FluentSystemIcons.chartLine
            case .circle?: return FluentSystemIcons.shapes
            case .customPath?: return FluentSystemIcons.edit
            }
        }
        let anySelected = !deck.selection.isEmpty
        // The gallery shows the section of the animation being edited (Entrance to begin with); More Effects has all four.
        let kind = first?.effect.kind ?? .entrance
        var gallery: [Widget] = [
            Chrome.bigToggle(effectIcon(nil), "None", anySelected && selected.isEmpty, fluent) { deck.setEntrance(nil) },
        ]
        for e in ShapeAnimation.Effect.gallery(kind) {
            gallery.append(Chrome.bigToggle(effectIcon(e), e.name, first?.effect == e, fluent) { deck.setEntrance(e) })
        }
        func sections(_ pick: @escaping (ShapeAnimation.Effect) -> Void) -> [MenuFlyoutItemBase] {
            ShapeAnimation.Kind.allCases.map { k in
                MenuFlyoutSubItem(text: Text(k.name), items: ShapeAnimation.Effect.gallery(k).map { e in
                    MenuFlyoutItem(text: Text(e.name),
                                   leading: Icon(first?.effect == e ? FluentSystemIcons.check : effectIcon(e), size: Chrome.iconSize, color: ink),
                                   onPressed: { pick(e) })
                })
            }
        }
        gallery.append(Chrome.menuButton(FluentSystemIcons.moreHorizontal, "More Effects", "Entrance, emphasis, exit and motion path effects",
                                         fluent, items: sections { deck.setEntrance($0) }, enabled: anySelected))
        var options: [MenuFlyoutItemBase] = []
        if let f = first, f.effect.hasDirection {
            options += ShapeAnimation.Direction.allCases.map { d in
                MenuFlyoutItem(text: Text(f.effect.directionName(d)),
                               leading: Icon(f.direction == d ? FluentSystemIcons.check : FluentSystemIcons.up,
                                             size: Chrome.iconSize, color: ink),
                               onPressed: { deck.editAnimations { $0.setDirection(d) } })
            }
        }
        // Grow/Shrink's size, Spin's turn, Transparency's amount.
        func amounts(_ choices: [(String, Double)]) -> [MenuFlyoutItemBase] {
            choices.map { name, v in
                MenuFlyoutItem(text: Text(name),
                               leading: Icon(abs((first?.amount ?? 0) - v) < 1e-6 ? FluentSystemIcons.check : FluentSystemIcons.settings,
                                             size: Chrome.iconSize, color: ink),
                               onPressed: { deck.editAnimations { $0.amount = v } })
            }
        }
        switch first?.effect {
        case .growShrink?:
            options += amounts([("Tiny", 1.1), ("Smaller", 0.5), ("Larger", 1.5), ("Huge", 4)])
        case .spin?:
            let turn = abs(first?.amount ?? 360), sign = (first?.amount ?? 360) < 0 ? -1.0 : 1
            options += amounts([("Clockwise", turn), ("Counterclockwise", -turn)])
            options.append(MenuFlyoutSeparator())
            options += amounts([("Quarter Spin", 90 * sign), ("Half Spin", 180 * sign), ("Full Spin", 360 * sign), ("Two Spins", 720 * sign)])
        case .transparency?:
            options += amounts([("25%", 0.75), ("50%", 0.5), ("75%", 0.25), ("100%", 0)])
        default: break
        }
        if deck.selection.contains(where: { $0.text != nil }), first != nil {
            if !options.isEmpty { options.append(MenuFlyoutSeparator()) }
            let byParagraph = deck.selectionByParagraph
            options += [
                MenuFlyoutItem(text: Text("As One Object"),
                               leading: Icon(byParagraph ? FluentSystemIcons.shapes : FluentSystemIcons.check, size: Chrome.iconSize, color: ink),
                               onPressed: { deck.setByParagraph(false) }),
                MenuFlyoutItem(text: Text("By Paragraph"),
                               leading: Icon(byParagraph ? FluentSystemIcons.check : FluentSystemIcons.bulletList, size: Chrome.iconSize, color: ink),
                               onPressed: { deck.setByParagraph(true) }),
            ]
        }
        // Trigger: the slide's clicks, or a click on one of its shapes.
        let trigger = first?.trigger
        let triggerItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("On Sequence of Clicks"),
                           leading: Icon(trigger == nil ? FluentSystemIcons.check : FluentSystemIcons.numberList, size: Chrome.iconSize, color: ink),
                           onPressed: { deck.setTrigger(nil) }),
            MenuFlyoutSubItem(text: Text("On Click of"), items: deck.triggerChoices.map { c in
                MenuFlyoutItem(text: Text(c.name),
                               leading: Icon(trigger == c.id ? FluentSystemIcons.check : FluentSystemIcons.shapes, size: Chrome.iconSize, color: ink),
                               onPressed: { deck.setTrigger(c.id) })
            }),
        ]
        let advanced = Chrome.group("Advanced Animation", fluent, [
            Chrome.menuButton(FluentSystemIcons.add, "Add Animation", "Another effect on the selected shape, after its others", fluent,
                              items: sections { deck.addAnimation($0) }, enabled: anySelected),
            Chrome.big(FluentSystemIcons.numberList, "Animation Pane", fluent) { [session] in session.onAnimationPane?() },
            Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.bolt, "Trigger", "Start the animation when a shape is clicked", fluent,
                                  items: triggerItems, enabled: first != nil),
                Chrome.small(FluentSystemIcons.paintBrush, deck.animationPainter == nil ? "Animation Painter" : "Click a shape to paint", fluent,
                             enabled: first != nil || deck.animationPainter != nil) {
                    if deck.animationPainter == nil { deck.copyAnimations() } else { deck.animationPainter = nil }
                    deck.notifyViewChanged()
                },
            ]),
        ])
        func seconds(_ v: Double) -> String { ChartPainter.label(v, percent: false) + " s" }
        let timing = Chrome.group("Timing", fluent, [Chrome.rows([
            Chrome.menuButton(FluentSystemIcons.clock, "Start: \(first?.start.name ?? "On Click")", "When the animation starts", fluent,
                              items: ShapeAnimation.Start.allCases.map { st in
                                  MenuFlyoutItem(text: Text(st.name),
                                                 leading: Icon(first?.start == st ? FluentSystemIcons.check : FluentSystemIcons.clock,
                                                               size: Chrome.iconSize, color: ink),
                                                 onPressed: { deck.editAnimations { $0.start = st } })
                              }),
            Chrome.menuButton(FluentSystemIcons.history, "Duration: \(seconds(first?.duration ?? 0.5))", "How long it takes", fluent,
                              items: [0.25, 0.5, 0.75, 1, 1.5, 2, 3].map { v in
                                  MenuFlyoutItem(text: Text(seconds(v)), onPressed: { deck.editAnimations { $0.duration = v } })
                              }),
        ]), Chrome.rows([
            Chrome.menuButton(FluentSystemIcons.history, "Delay: \(seconds(first?.delay ?? 0))", "A pause before it starts", fluent,
                              items: [0, 0.25, 0.5, 1, 2, 3].map { v in
                                  MenuFlyoutItem(text: Text(seconds(v)), onPressed: { deck.editAnimations { $0.delay = v } })
                              }),
        ])])
        let index = deck.selectedAnimationIndices.first
        let order = Chrome.group("Order", fluent, [Chrome.rows([
            Chrome.small(FluentSystemIcons.chevronUp, "Move Earlier", fluent, enabled: (index ?? 0) > 0) {
                if let i = index { deck.moveAnimation(i, by: -1) }
            },
            Chrome.small(FluentSystemIcons.chevronDown, "Move Later", fluent,
                         enabled: index.map { $0 < deck.currentSlide.animations.count - 1 } ?? false) {
                if let i = index { deck.moveAnimation(i, by: 1) }
            },
        ])])
        return [
            preview,
            Chrome.group("Animation", fluent, gallery + [
                Chrome.menuButton(FluentSystemIcons.settings, "Effect Options", "Direction, amount and sequence", fluent, items: options,
                                  enabled: !options.isEmpty),
            ]),
            timing,
            advanced,
            order,
        ]
    }

    func _chartTypeItems(_ fluent: FluentThemeData, current: ChartType?,
                                 _ pick: @escaping (ChartType) -> Void) -> [MenuFlyoutItemBase] {
        ChartType.allCases.map { type in
            MenuFlyoutItem(text: Text(type.name),
                           leading: Icon(current == type ? FluentSystemIcons.check : type.icon,
                                         size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                           onPressed: { pick(type) })
        }
    }

    /// The selected chart's tab: its kind, its data, the parts it shows.
    /// The SmartArt Design tab: the graphic's shapes added, moved and levelled, acting on the node the user is on (the
    /// last top-level one when the whole graphic is selected), and its Text pane.
    func _smartArtDesign(_ deck: SmartArtDesignHost, _ fluent: FluentThemeData) -> [Widget] {
        guard deck.smartArtOutline != nil else { return [] }
        let ink = fluent.resources.textFillColorPrimary
        func add(_ name: String, _ place: SmartArtAdd) -> MenuFlyoutItemBase {
            MenuFlyoutItem(text: Text(name), leading: Icon(FluentSystemIcons.add, size: Chrome.iconSize, color: ink),
                           onPressed: { deck.smartArtAddShape(place) })
        }
        func move(_ icon: IconData, _ name: String, _ m: SmartArtMove) -> Widget {
            Chrome.small(icon, name, fluent, enabled: deck.smartArtCanMove(m)) { deck.smartArtMove(m) }
        }
        func tick(_ on: Bool) -> Widget {
            on ? Icon(FluentSystemIcons.check, size: Chrome.iconSize, color: ink) : SizedBox(width: Chrome.iconSize, height: Chrome.iconSize)
        }
        return [
            Chrome.group("Create Graphic", fluent, [
                Chrome.rows([
                    Chrome.menuButton(FluentSystemIcons.add, "Add Shape", "Add a shape to the graphic", fluent, items: [
                        add("Add Shape After", .after), add("Add Shape Before", .before),
                        add("Add Shape Above", .above), add("Add Shape Below", .below),
                    ]),
                    Chrome.small(FluentSystemIcons.bulletList, "Text Pane", fluent) { [session] in session.onSmartArtTextPane?() },
                ]),
                Chrome.rows([
                    move(FluentSystemIcons.indentDecrease, "Promote", .promote),
                    move(FluentSystemIcons.indentIncrease, "Demote", .demote),
                ]),
                Chrome.rows([
                    move(FluentSystemIcons.chevronUp, "Move Up", .up),
                    move(FluentSystemIcons.chevronDown, "Move Down", .down),
                ]),
            ]),
            Chrome.group("Layouts", fluent, [
                Chrome.menuButton(FluentSystemIcons.shapes, "Change Layout", "Arrange the shapes another way", fluent,
                                  items: SmartArtCatalog.layouts.map { layout in
                                      MenuFlyoutItem(text: Text(layout.name), leading: tick(deck.smartArtLayout == layout),
                                                     onPressed: { deck.setSmartArtLayout(layout) })
                                  }),
            ]),
            Chrome.group("SmartArt Styles", fluent, [
                Chrome.rows([
                    Chrome.menuButton(FluentSystemIcons.paintBrush, "Change Colors", "Colour the graphic's shapes", fluent,
                                      items: _smartArtColorItems(deck, fluent)),
                    Chrome.menuButton(FluentSystemIcons.grid, "Styles", "How the shapes are outlined and shaded", fluent,
                                      items: SmartArtCatalog.styles.map { style in
                                          MenuFlyoutItem(text: Text(style.name), leading: tick(deck.smartArtStyle == style),
                                                         onPressed: { deck.setSmartArtStyle(style) })
                                      }),
                ]),
            ]),
        ]
    }

    /// Change Colors: each scheme with the colours its first shapes take, the current one ticked.
    private func _smartArtColorItems(_ deck: SmartArtDesignHost, _ fluent: FluentThemeData) -> [MenuFlyoutItemBase] {
        let theme = deck.smartArtTheme
        func resolve(_ name: String) -> Color {
            if name.hasPrefix("accent"), let n = Int(name.dropFirst(6)), (1 ... 6).contains(n), theme.accents.count >= n {
                return theme.accents[n - 1]
            }
            return name == "lt1" ? theme.background : theme.text
        }
        let current = deck.smartArtColors
        return SmartArtCatalog.colors.map { c in
            let swatches = c.colors.prefix(4).map { name -> Widget in
                let fill = c.outlined ? theme.background : resolve(name)
                return Padding(padding: EdgeInsets(left: 0, top: 0, right: 2, bottom: 0), child: SizedBox(width: 10, height: 10,
                    child: DecoratedBox(decoration: BoxDecoration(color: fill, border: c.outlined
                        ? Border.all(color: resolve(name), width: 1.5) : nil), child: nil)))
            }
            let tick: Widget = current == c
                ? Icon(FluentSystemIcons.check, size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary)
                : SizedBox(width: Chrome.iconSize, height: Chrome.iconSize)
            return MenuFlyoutItem(text: Text(c.name), leading: Row(mainAxisSize: .min, children: [tick, SizedBox(width: 4)] + swatches),
                                  onPressed: { deck.setSmartArtColors(c) })
        }
    }

    private func _chartDesign(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        guard let shape = deck.selectedChart, let chart = shape.chart else { return [] }
        return chartDesignGroups(chart, fluent, theme: deck.theme, set: { deck.setChart(shape, $0) },
                                 altText: { [session] in session.onAltText?() }, delete: { deck.deleteSelection() })
    }

    /// The Chart Design tab of `chart` (Slides' and Word's): its kind, its data, the parts it shows. `set` makes a
    /// changed chart the selected one's; Edit Data opens the host's data pane (`onChartData`).
    func chartDesignGroups(_ chart: Chart, _ fluent: FluentThemeData, theme: DeckTheme, set apply: @escaping (Chart) -> Void,
                           altText: @escaping () -> Void, delete: @escaping () -> Void,
                           styles: [(name: String, current: Bool, apply: () -> Void)] = []) -> [Widget] {
        func set(_ edit: @escaping (inout Chart) -> Void) -> () -> Void {
            { var c = chart; edit(&c); apply(c) }
        }
        let stackable = [.column, .bar, .line, .area].contains(chart.type)
        let groupings: [(String, Bool, Bool)] = [("Clustered", false, false), ("Stacked", true, false), ("100% Stacked", true, true)]
        let layouts = ChartQuickLayout.layouts(for: chart)
        return [
            Chrome.group("Type", fluent, [
                FlatButton(child: Padding(padding: EdgeInsets(left: 6, top: 2, right: 6, bottom: 2),
                    child: Column(mainAxisAlignment: .center, crossAxisAlignment: .center, children: [
                        Icon(chart.type.icon, size: Chrome.bigIconSize, color: fluent.resources.textFillColorPrimary),
                        Chrome.vgap(4),
                        Text("Change Chart Type", style: fluent.typography.caption),
                    ])), tip: "Change the kind of chart", width: nil, height: Chrome.rowHeight * 2 + 6,
                    menu: _chartTypeItems(fluent, current: chart.type) { type in apply(chart.converted(to: type)) }),
            ]),
            Chrome.group("Data", fluent, [
                Chrome.rows([
                    Chrome.small(FluentSystemIcons.sort, "Switch Row/Column", fluent, enabled: ChartElements.canSwitch(chart)) {
                        apply(ChartElements.switched(chart))
                    },
                    Chrome.small(FluentSystemIcons.table, "Select Data", fluent) { [session] in session.onChartData?(true) },
                ]),
                Chrome.big(FluentSystemIcons.tableEdit, "Edit Data", fluent) { [session] in session.onChartData?(true) },
            ]),
        ] + (layouts.isEmpty ? [] : [
            Chrome.group("Chart Layouts", fluent, [Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.grid, "Quick Layout", "Set the chart's elements in one step", fluent,
                                  items: layouts.map { layout in
                                      MenuFlyoutItem(text: Text(layout.name + "  (" + layout.summary + ")"),
                                                     leading: Icon(layout.matches(chart) ? FluentSystemIcons.check : FluentSystemIcons.grid,
                                                                   size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                                                     onPressed: { apply(layout.applied(to: chart)) })
                                  }),
            ])]),
        ] as [Widget]) + [
            Chrome.group("Chart Styles", fluent, [Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.paintBrush, "Change Colors", "Colour the series from the theme", fluent,
                                  items: _paletteItems(chart, fluent, theme: theme, apply: apply)),
            ] + (styles.isEmpty ? [] : [
                // (Word: the chart's styles, as Word writes each into the chart; WordChartStyles)
                Chrome.menuButton(FluentSystemIcons.chartColumn, "Chart Styles", "Format the whole chart in one step", fluent,
                                  items: styles.map { s in
                                      MenuFlyoutItem(text: Text(s.name),
                                                     leading: Icon(s.current ? FluentSystemIcons.check : FluentSystemIcons.chartColumn,
                                                                   size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                                                     onPressed: s.apply)
                                  }),
            ] as [Widget]))]),
            Chrome.group("Chart Elements", fluent, [
                Chrome.rows([
                    Chrome.menuButton(FluentSystemIcons.add, "Add Chart Element", "Add or change the chart's title, axes, labels, gridlines and legend",
                                      fluent, items: addChartElementItems(chart, fluent, apply: apply)),
                    Chrome.menuButton(FluentSystemIcons.chartColumn, "Grouping", "Clustered or stacked", fluent,
                                      items: stackable ? groupings.map { name, stacked, percent in
                                          MenuFlyoutItem(text: Text(name),
                                                         leading: Icon(chart.stacked == stacked && chart.percent == percent
                                                                       ? FluentSystemIcons.check : chart.type.icon,
                                                                       size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary),
                                                         onPressed: set { $0.stacked = stacked; $0.percent = percent })
                                      } : []),
                ]),
            ] + (session.onChartFormat == nil ? [] : [
                Chrome.small(FluentSystemIcons.paintBrush, "Format Chart", fluent) { [session] in session.onChartFormat?() },
            ])),
            Chrome.group("Accessibility", fluent, [
                Chrome.big(FluentSystemIcons.info, "Alt Text", fluent, action: altText),
            ]),
            Chrome.group("Arrange", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.delete, "Delete Chart", fluent, action: delete),
            ])]),
        ]
    }

    /// Change Colors: Office's colourful palettes, then its monochromatic ones, each with its first colours, the
    /// current one ticked.
    private func _paletteItems(_ chart: Chart, _ fluent: FluentThemeData, theme: DeckTheme,
                               apply: @escaping (Chart) -> Void) -> [MenuFlyoutItemBase] {
        let accents = theme.accents, dark = theme.text
        func item(_ p: ChartPalette) -> MenuFlyoutItemBase {
            let n = chart.type.isPie ? chart.categories.count : chart.series.count
            let swatches = (0 ..< max(1, min(4, n))).map { i -> Widget in
                let c = ChartPalette.resolve(p.element(i, of: max(1, n)), accents: accents, dark: dark) ?? dark
                return Padding(padding: EdgeInsets(left: 0, top: 0, right: 2, bottom: 0),
                               child: SizedBox(width: 10, height: 10, child: ColoredBox(color: c)))
            }
            let tick: Widget = p.matches(chart, accents: accents, dark: dark)
                ? Icon(FluentSystemIcons.check, size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary)
                : SizedBox(width: Chrome.iconSize, height: Chrome.iconSize)
            return MenuFlyoutItem(text: Text(p.name), leading: Row(mainAxisSize: .min, children: [tick, SizedBox(width: 4)] + swatches),
                                  onPressed: { apply(p.applied(to: chart, accents: accents, dark: dark)) })
        }
        return ChartPalette.colorful.map(item) + [MenuFlyoutSeparator()] + ChartPalette.monochromatic.map(item)
    }

    /// Picture Format > Transparency: PowerPoint's presets, the current one ticked.
    private func _pictureTransparencyMenu(_ deck: DeckController, _ fluent: FluentThemeData) -> Widget {
        let current: Double? = deck.selection.first { $0.picture != nil }.map { (1 - $0.pictureAlpha) * 100 }
        let presets: [Double] = [0, 15, 30, 50, 65, 80, 95]
        let items: [MenuFlyoutItem] = presets.map { (pct: Double) -> MenuFlyoutItem in
            let on = current.map { abs($0 - pct) < 0.5 } ?? false
            let icon = Icon(on ? FluentSystemIcons.check : FluentSystemIcons.brightness,
                            size: Chrome.iconSize, color: fluent.resources.textFillColorPrimary)
            return MenuFlyoutItem(text: Text("Transparency: \(Int(pct))%"), leading: icon,
                                  onPressed: { deck.setPictureTransparency(pct) })
        }
        return Chrome.menuButton(FluentSystemIcons.brightness, "Transparency", "How much of the slide shows through the picture", fluent, items: items)
    }

    /// Picture Format > Corrections: PowerPoint's Brightness/Contrast grid (-40...+40 % in steps of 20 each), and a reset.
    private func _pictureCorrectionsMenu(_ deck: DeckController, _ fluent: FluentThemeData) -> Widget {
        let pic = deck.selection.first { $0.picture != nil }
        let aspect = pic.map { $0.frame.width / max(1, $0.frame.height) } ?? 4.0 / 3
        let grid = CorrectionsGridMenuItem(
            image: { [weak deck] in pic?.picture.flatMap { deck?.pictureImages?.image($0) } }, aspect: aspect,
            current: pic.map { ($0.pictureBrightness * 100, $0.pictureContrast * 100) },
            accent: fluent.accentColor.defaultBrushFor(fluent.brightness), hover: fluent.resources.subtleFillColorSecondary,
            onChoose: { b, c in deck.setPictureCorrection(brightness: b, contrast: c) })
        return Chrome.menuButton(FluentSystemIcons.brightness, "Corrections", "Brightness and contrast of the picture", fluent,
                                 items: pic == nil ? [] : [grid])
    }

    private func _slidePictureFormat(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        let crops: [(String, Double)] = [("Square", 1), ("4:3", 4.0 / 3), ("3:2", 1.5), ("16:9", 16.0 / 9), ("3:4 Portrait", 0.75)]
        return [
            Chrome.group("Adjust", fluent, [
                Chrome.big(FluentSystemIcons.image, "Change Picture", fluent) { [session] in session.onChangePicture?() },
                Chrome.big(FluentSystemIcons.refresh, "Reset Picture", fluent) { deck.resetPictures() },
                Chrome.big(FluentSystemIcons.info, "Alt Text", fluent) { [session] in session.onAltText?() },
                Chrome.big(FluentSystemIcons.zip, "Compress Pictures", fluent) { [session] in session.onCompressPictures?() },
                _pictureCorrectionsMenu(deck, fluent),
                _pictureTransparencyMenu(deck, fluent),
            ]),
            // Picture Styles: the border (colour, weight, dashes; no arrowheads) and the effects (shadow, glow,
            // reflection, soft edges, bevel, 3-D rotation) a shape has. (The gallery of PowerPoint's named styles waits on its values.)
            Chrome.group("Picture Styles", fluent, [Chrome.rows([
                _shapeColorMenu(FluentSystemIcons.edit, "Picture Border", deck, fluent, outline: true, arrows: false),
                Chrome.vgap(4),
                Chrome.menuButton(FluentSystemIcons.textEffects, "Picture Effects", "Shadow, glow, reflection, soft edges",
                                  fluent, items: _effectItems(deck, fluent)),
            ])]),
            Chrome.group("Size", fluent, [
                Chrome.bigToggle(FluentSystemIcons.cut, "Crop", deck.cropping != nil, fluent) {
                    if deck.cropping != nil { deck.endCrop() } else { deck.beginCrop() }
                },
                Chrome.rows([
                Chrome.menuButton(FluentSystemIcons.pageFit, "Crop to Aspect", "Crop to an aspect ratio, or fill or fit the frame", fluent,
                                  items: crops.map { name, ratio in
                                      MenuFlyoutItem(text: Text(name), onPressed: { deck.cropPictures(aspect: ratio) })
                                  } + [
                                      MenuFlyoutSeparator(),
                                      MenuFlyoutItem(text: Text("Fill"), onPressed: { deck.cropPictures(fit: false) }),
                                      MenuFlyoutItem(text: Text("Fit"), onPressed: { deck.cropPictures(fit: true) }),
                                  ]),
                Chrome.menuButton(FluentSystemIcons.shapes, "Crop to Shape", "Cut the picture to the outline of a shape", fluent,
                                  items: [ShapeGridMenuItem(ink: fluent.resources.textFillColorPrimary,
                                                            hover: fluent.resources.subtleFillColorSecondary,
                                                            outlinesOnly: true) { preset in deck.setPictureGeometry(preset) }]),
                ]),
            ]),
            Chrome.group("Arrange", fluent, [Chrome.rows([
                Chrome.small(FluentSystemIcons.chevronUp, "Bring to Front", fluent) { deck.arrange(.front) },
                Chrome.small(FluentSystemIcons.chevronDown, "Send to Back", fluent) { deck.arrange(.back) },
            ])]),
        ]
    }

    private func _slidesView(_ fluent: FluentThemeData) -> [Widget] {
        [
            Chrome.group("Presentation Views", fluent, [
                Chrome.bigToggle(FluentSystemIcons.onePage, "Normal", !session.slidesSorter && !session.slidesOutline && !(session.deck?.notesPageView ?? false), fluent) { [session] in
                    session.onSlidesView?(false)
                },
                Padding(key: ValueKey("view.outline"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                        child: Chrome.bigToggle(FluentSystemIcons.document, "Outline View", session.slidesOutline && !session.slidesSorter, fluent) { [session] in
                    session.onSlidesOutline?()
                }),
                Padding(key: ValueKey("view.notesPage"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                        child: Chrome.bigToggle(FluentSystemIcons.document, "Notes Page", (session.deck?.notesPageView ?? false) && !session.slidesSorter, fluent) { [session] in
                    session.onSlidesNotesPage?()
                }),
                Chrome.bigToggle(FluentSystemIcons.grid, "Slide Sorter", session.slidesSorter, fluent) { [session] in
                    session.onSlidesView?(true)
                },
                Padding(key: ValueKey("view.slideMaster"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0),
                        child: Chrome.bigToggle(FluentSystemIcons.document, "Slide Master", session.deck?.inMasterView ?? false, fluent) { [session] in
                    session.onMasterView?(true)
                }),
            ]),
            // Three rows share the room above the caption (Chrome.rows), so Guides is not clipped (Mac job 112).
            Chrome.group("Show", fluent, [
                Chrome.rows([
                    Padding(key: ValueKey("view.ruler"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Chrome.textToggle("Ruler", session.deck?.showRuler ?? false, fluent) { [session] in
                        if let d = session.deck { d.setShowRuler(!d.showRuler) }
                    }),
                    Padding(key: ValueKey("view.gridlines"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Chrome.textToggle("Gridlines", session.deck?.showGridlines ?? false, fluent) { [session] in
                        if let d = session.deck { d.setShowGridlines(!d.showGridlines) }
                    }),
                    Padding(key: ValueKey("view.guides"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Chrome.textToggle("Guides", session.deck?.grid.showGuides ?? false, fluent) { [session] in
                        if let d = session.deck { d.setShowGuides(!d.grid.showGuides) }
                    }),
                ]),
                Padding(key: ValueKey("view.gridSettings"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Chrome.big(FluentSystemIcons.grid, "Grid Settings", fluent) { [session] in session.onGridDialog?() }),
            ]),
            Chrome.group("Zoom", fluent, [
                Padding(key: ValueKey("view.zoom"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Chrome.big(FluentSystemIcons.zoomIn, "Zoom", fluent) { [session] in session.onZoomDialog?() }),
                Padding(key: ValueKey("view.zoomIn"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Chrome.big(FluentSystemIcons.zoomIn, "Zoom In", fluent) { [session] in session.deck?.stepViewZoom(1) }),
                Padding(key: ValueKey("view.zoomOut"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Chrome.big(FluentSystemIcons.zoomOut, "Zoom Out", fluent) { [session] in session.deck?.stepViewZoom(-1) }),
                Padding(key: ValueKey("view.fit"), padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: 0), child: Chrome.big(FluentSystemIcons.pageFit, "Fit to Window", fluent) { [session] in session.deck?.fitView() }),
            ]),
        ]
    }
}

extension Ribbon {
    /// Table Design: the table's header row and banded rows, each one undo step.
    func _slideTableDesign(_ deck: DeckController, _ fluent: FluentThemeData) -> [Widget] {
        let o = deck.selectedTableOptions ?? DeckController.TableOptions()
        let shading = Chrome.colorMenu(FluentSystemIcons.highlight, "Shading", fluent,
                                       colors: OfficeColors.highlight, none: "No Shading", title: "Shading") { col in
            // The cells the user selected; with no cell selection, the whole table.
            let t = deck.selection.first?.text
            let block = t.flatMap { $0.selection.block ?? ($0.selection.isCollapsed ? nil : $0.targetCellBlock) }
            deck.setTableShading(col, block: block)
        }
        var looks: [(String, DeckController.TableLook)] = [("No Style, Table Grid", .plain)]
        for i in 0 ..< min(6, deck.theme.accents.count) { looks.append(("Medium Style 2 - Accent \(i + 1)", .accent(i))) }
        func menu(_ title: String, _ tip: String, _ looks: [(String, DeckController.TableLook, Color?)]) -> Widget {
            Chrome.menuButton(FluentSystemIcons.grid, title, tip, fluent,
                items: looks.map { name, look, swatch in
                    MenuFlyoutItem(text: Text(name), leading: SizedBox(width: 14, height: 14, child: DecoratedBox(decoration: BoxDecoration(
                                       color: swatch ?? deck.tableLookColor(look) ?? Color(0xFFFFFFFF),
                                       border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1)))),
                                   onPressed: { deck.applyTableLook(look) }) as MenuFlyoutItemBase })
        }
        let styles = menu("Table Styles", "Choose a table style", looks.map { ($0.0, $0.1, nil) })
        // The built-in families, as PowerPoint groups them: Themed, Light, Medium (1, 3, 4), Dark.
        func family(_ word: String) -> [(String, DeckController.TableLook, Color?)] {
            var out: [(String, DeckController.TableLook, Color?)] = []
            for (name, plain, accents) in PptxTemplates.builtinTableStyleFamilyList where name.hasPrefix(word) && name != "Medium Style 2" {
                if let plain { out.append((name, .builtin(plain), word == "Dark" ? Color(0xFF404040) : Color(0xFFFFFFFF))) }
                // Dark Style 2 has three ids, each for a PAIR of accents (1/2, 3/4, 5/6): header and body take one each.
                let paired = accents.count == 3
                for (i, id) in accents.enumerated() {
                    let a = paired ? i * 2 : i
                    guard a < deck.theme.accents.count else { continue }
                    let label = paired ? "Accent \(a + 1)/Accent \(a + 2)" : "Accent \(a + 1)"
                    out.append(("\(name) - \(label)", .builtin(id), deck.theme.accents[a]))
                }
            }
            return out
        }
        let more = [menu("Themed", "Themed table styles", family("Themed")), menu("Light", "Light table styles", family("Light")),
                    menu("Medium", "Medium table styles", family("Medium")), menu("Dark", "Dark table styles", family("Dark"))]
        // Borders and the pen: the cells the user selected, else the whole table.
        func block() -> CellBlock? {
            let t = deck.selection.first?.text
            return t.flatMap { $0.selection.block ?? ($0.selection.isCollapsed ? nil : $0.targetCellBlock) }
        }
        func lay(_ sides: Set<DeckController.TableBorderSide>, erase: Bool = false) -> () -> Void {
            { deck.setTableBorders(sides, line: erase ? nil : deck.tablePen.line, block: block()) }
        }
        let outside: Set<DeckController.TableBorderSide> = [.top, .bottom, .left, .right]
        let borderItems: [MenuFlyoutItemBase] = [
            MenuFlyoutItem(text: Text("Bottom Border"), onPressed: lay([.bottom])),
            MenuFlyoutItem(text: Text("Top Border"), onPressed: lay([.top])),
            MenuFlyoutItem(text: Text("Left Border"), onPressed: lay([.left])),
            MenuFlyoutItem(text: Text("Right Border"), onPressed: lay([.right])),
            MenuFlyoutSeparator(),
            MenuFlyoutItem(text: Text("No Border"), onPressed: lay(Set(DeckController.TableBorderSide.allCases), erase: true)),
            MenuFlyoutItem(text: Text("All Borders"), onPressed: lay(Set(DeckController.TableBorderSide.allCases))),
            MenuFlyoutItem(text: Text("Outside Borders"), onPressed: lay(outside)),
            MenuFlyoutItem(text: Text("Inside Borders"), onPressed: lay([.insideH, .insideV])),
            MenuFlyoutItem(text: Text("Inside Horizontal Border"), onPressed: lay([.insideH])),
            MenuFlyoutItem(text: Text("Inside Vertical Border"), onPressed: lay([.insideV])),
        ]
        let dashItems: [MenuFlyoutItemBase] = DeckController.penDashes.map { d in
            MenuFlyoutItem(text: Text((deck.tablePen.dash == d.name ? "✓ " : "") + d.label), onPressed: { deck.tablePen.dash = d.name; deck.notifyViewChanged() }) }
        let weightItems: [MenuFlyoutItemBase] = DeckController.penWeights.map { w in
            let label = w == w.rounded() ? "\(Int(w))" : "\(w)"
            return MenuFlyoutItem(text: Text((deck.tablePen.width == w ? "✓ " : "") + label + " pt"), onPressed: { deck.tablePen.width = w; deck.notifyViewChanged() }) }
        let penColor = Chrome.colorMenu(FluentSystemIcons.textColor, "Pen Color", fluent,
                                        colors: OfficeColors.text, none: "Automatic") { col in
            deck.tablePen.color = col ?? Color(0xFF000000); deck.notifyViewChanged() }
        let bordersGroup = Chrome.group("Draw Borders", fluent, [
            Chrome.rows([Chrome.menuButton(FluentSystemIcons.table, "Borders", "Borders", fluent, items: borderItems),
                         Chrome.menuButton(nil, "Pen Style", "Pen style", fluent, items: dashItems),
                         Chrome.menuButton(nil, "Pen Weight", "Pen weight", fluent, items: weightItems)]),
            Chrome.gap(8),
            Chrome.rows([penColor,
                         Chrome.textToggle("Draw Borders", deck.tableTool == .draw, fluent) { deck.tableTool = deck.tableTool == .draw ? .none : .draw },
                         Chrome.textToggle("Eraser", deck.tableTool == .erase, fluent) { deck.tableTool = deck.tableTool == .erase ? .none : .erase }]),
            Chrome.gap(8),
            Chrome.rows([Chrome.textToggle("Reset to Table Style", false, fluent) { deck.resetTableToStyle(block: block()) }]),
        ])
        return [Chrome.group("Table Styles", fluent, [Chrome.rows([styles, shading]), Chrome.rows(Array(more.prefix(2))), Chrome.rows(Array(more.suffix(2)))]),
                Chrome.group("Table Style Options", fluent, [
            Chrome.rows([
                Chrome.textToggle("Header Row", o.headerRow, fluent) { var n = o; n.headerRow.toggle(); deck.setTableOptions(n) },
                Chrome.textToggle("Total Row", o.totalRow, fluent) { var n = o; n.totalRow.toggle(); deck.setTableOptions(n) },
                Chrome.textToggle("Banded Rows", o.bandedRows, fluent) { var n = o; n.bandedRows.toggle(); deck.setTableOptions(n) },
            ]),
            Chrome.rows([
                Chrome.textToggle("First Column", o.firstColumn, fluent) { var n = o; n.firstColumn.toggle(); deck.setTableOptions(n) },
                Chrome.textToggle("Last Column", o.lastColumn, fluent) { var n = o; n.lastColumn.toggle(); deck.setTableOptions(n) },
                Chrome.textToggle("Banded Columns", o.bandedColumns, fluent) { var n = o; n.bandedColumns.toggle(); deck.setTableOptions(n) },
            ]),
        ]), bordersGroup]
    }
}
