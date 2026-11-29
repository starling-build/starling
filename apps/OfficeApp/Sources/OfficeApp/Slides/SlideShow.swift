// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The slide show (S5): the deck's visible slides, one at a time,
// letterboxed on black and drawn by SlidePainter at full size, with the
// slide's transition played on the way in. PowerPoint's keys: → ↓ Space
// Return PageDown N and a click go on; ← ↑ Backspace PageUp P go back;
// Home and End; a number then Return jumps; B and W blank the screen; Esc
// ends. After the last slide comes PowerPoint's black end screen.

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

final class SlideShowView: StatefulWidget {
    let deck: DeckController
    /// Pictures already decoded for the editor, shared rather than redone.
    let images: SlideTextCache
    /// Index into `deck.slides` to start at.
    let start: Int
    /// Presenter view: the slide beside the next one, the notes, a timer.
    let presenter: Bool
    /// Rehearse Timings: the show times each slide and offers to keep the times.
    let rehearse: Bool
    let onEnd: () -> Void
    let landing: Bool
    let onSlideChanged: ((Int) -> Void)?
    /// The deck index of each slide the show puts up (not the black end screen): the editor goes back to the last one.
    let onShown: ((Int) -> Void)?

    init(deck: DeckController, images: SlideTextCache, start: Int, presenter: Bool = false, rehearse: Bool = false,
         onEnd: @escaping () -> Void, key: (any Key)? = nil, landing: Bool = false,
         onSlideChanged: ((Int) -> Void)? = nil, onShown: ((Int) -> Void)? = nil) {
        self.deck = deck
        self.images = images
        self.start = start
        self.presenter = presenter
        self.rehearse = rehearse
        self.onEnd = onEnd
        self.landing = landing
        self.onSlideChanged = onSlideChanged
        self.onShown = onShown
        super.init(key: key)
    }

    override func createState() -> State<StatefulWidget> { SlideShowState() }
}

final class SlideShowState: State<StatefulWidget>, TickerProvider {
    private var _order: [Int] = []
    /// Position in `_order`; `_order.count` is the end screen.
    private(set) var _at = 0
    private var _from: Int? = nil
    /// Random: the kind drawn for the transition playing.
    private var _randomKind: SlideTransition.Kind = .fade
    private var _controller: AnimationController!
    private var _blank: Color? = nil
    private var _digits = ""
    private var _pointerStart: Offset?
    /// A finger on the show (iPad): where it landed, the press-and-hold that raises the controls, and whether they are up.
    /// A finger has no Escape, no right button and no arrow keys, so the controls are how it goes back and ends the show.
    private let _touch = TouchMenuTrigger()
    private var _touchStart: Offset?
    private(set) var _controlsShown = false
    /// Whether a finger drives this show (an iPad, or any touch seen in it): then a button stays in the corner that
    /// raises the controls. A hold or a second finger raises them too, but nothing on screen says so, and with the pen
    /// in hand a hold draws a dot: without the button a finger could not put the pen down or end the show.
    private(set) var _sawTouch = PaneArrangement.isTouchDevice
    private var _controlsOpenedByThisTouch = false
    private var _controlsGeneration = 0
    private var _assetRevision = 0
    private let _focus = FocusNode(debugLabel: "slide show")
    private let _chords = KeyChordTracker()
    /// Text laid out at show size: a cache of its own, so the thumbnails'
    /// and the show's layouts do not evict each other.
    private var _cache: SlideTextCache!
    private var _cursorGeneration = 0
    private var _advanceGeneration = 0
    /// Presenter view: the notes' type size, and whether the grid of every slide is open.
    private(set) var _notesSize = 22.0
    private(set) var _seeAll = false
    /// The editor's repaint-on-decode, restored when the show ends.
    private var _sourceDecoded: (() -> Void)?
    /// The current slide's animations: groups played so far, and the one
    /// playing (its progress is `_build`'s value over the group's length).
    private var _plan = AnimationPlan([])
    private var _played = 0
    private var _playing = false
    /// The trigger shape whose sequence is playing (nil: the slide's own clicks).
    private var _seq: Int? = nil
    /// How far each trigger shape's sequence has played.
    private var _triggered: [Int: AnimationPlan.Progress] = [:]
    private var _build: AnimationController!
    /// Presenter view's timer: time banked before the last start, and when
    /// it last started (nil while paused).
    private var _timerBanked = 0.0
    private var _timerSince: Date? = Date()
    private var _clockGeneration = 0
    /// Rehearse Timings: seconds spent on each slide (by deck index), the running slide's clock, and the keep-the-times question.
    private(set) var _rehearsed: [Int: Double] = [:]
    private var _slideBanked = 0.0
    private var _slideSince: Date? = Date()
    private(set) var _asking = false
    /// Clips playing or paused on the current slide, by shape id, and the
    /// video frame last decoded for each. Poster drawing never depends on these.
    private var _players: [Int: MediaPlayer] = [:]
    private var _videoFrames: [Int: Image] = [:]
    private var _mediaGeneration = 0
    private var _decoding: Set<Int> = []
    /// Clips the slide's own timing has started (Automatically, In Click Sequence), so each starts once a visit,
    /// and the clips whose trimmed start has been sought.
    private var _clipsCued: Set<Int> = []
    private var _trimSought: Set<Int> = []
    private var _frameSerial = 0
    /// S-TX-4 actions: the slides shown before (Last Slide Viewed), the action under the pointer, the sound an action
    /// plays, and the shape Highlight click lights up for a moment.
    private(set) var _viewed: [Int] = []
    private var _hoverKey: String? = nil
    private var _actionPlayer: MediaPlayer? = nil
    private var _soundGeneration = 0
    private(set) var actionSoundsPlayed: [String] = []
    private(set) var _highlight: Rect? = nil
    private var _highlightGeneration = 0
    // Pen, highlighter, eraser and laser pointer.
    private(set) var _tool: ShowTool = .arrow
    /// The ink drawn in this show, by index in `deck.slides`: it stays on its slide when the show moves on and back.
    private(set) var _ink: [Int: [ShowInkStroke]] = [:]
    private var _drawing = false
    private(set) var _penColor = ShowInkStroke.penColors[0].color
    private var _inkRevision = 0
    /// The laser's spot in slide points (nil: not over the slide).
    private(set) var _laser: Offset? = nil
    /// The show ended with ink on it: keep it on the slides or discard it.
    private(set) var _askingInk = false
    private let _showKey = GlobalKey<State<StatefulWidget>>()
    /// The finger drawing (one at a time).
    private var _inkPointer: Int? = nil
    // The slide picker (every slide of the show; pick one to go there) and zoom.
    /// The picker is open over the show (the presenter view's is "See all slides"), and the slide (show position) chosen in it.
    private(set) var _picking = false
    private(set) var _pickAt = 0
    private let _gridKey = GlobalKey<State<StatefulWidget>>()
    /// How far the slide is zoomed in (1: the whole slide) and the slide point in the middle of the view.
    private(set) var _zoom = 1.0
    private(set) var _zoomCenter = Offset(0, 0)
    /// "Zoom" was pressed: the next click zooms in on the point clicked.
    private(set) var _zoomPicking = false
    /// A press while zoomed: where it went down and the view's middle then. A drag pans; a press that stays put clicks.
    private var _panStart: (at: Offset, center: Offset, moved: Bool)? = nil

    private var _w: SlideShowView { widget as! SlideShowView }

    func createTicker(_ onTick: @escaping TickerCallback) -> Ticker { Ticker(onTick) }

    override func initState() {
        super.initState()
        bind(_focus)
        let deck = _w.deck
        _order = _w.landing ? deck.slides.indices.filter { !deck.slides[$0].hidden } : deck.showOrder()
        if _order.isEmpty { _order = Array(deck.slides.indices) }
        // Starting on a hidden slide shows it anyway, as PowerPoint does.
        if let i = _order.firstIndex(of: _w.start) { _at = i } else {
            _order.insert(_w.start, at: _order.firstIndex { $0 > _w.start } ?? _order.count)
            _at = _order.firstIndex(of: _w.start) ?? 0
        }
        _cache = SlideTextCache(images: _w.images)
        SystemFontsNotifier.shared.addListener({ [weak self] in
            guard let self else { return }
            self._cache = SlideTextCache(images: self._w.images)
            if self.mounted { self.setState { self._assetRevision &+= 1 } }
        }, owner: self)
        // Pictures decode in the editor's cache: repaint the show when one
        // lands there too.
        _sourceDecoded = _w.images.onImageDecoded
        _w.images.onImageDecoded = { [weak self, previous = _sourceDecoded] in
            previous?()
            if let self, self.mounted { self.setState { self._assetRevision &+= 1 } }
        }
        _controller = AnimationController(duration: .milliseconds(500), vsync: self)
        _controller.value = 1
        _controller.addListener({ [weak self] in self?.setState {} }, owner: self)
        _build = AnimationController(duration: .milliseconds(500), vsync: self)
        _build.addListener({ [weak self] in self?.setState {} }, owner: self)
        _build.addStatusListener({ [weak self] status in
            guard let self, status == .completed, self._playing else { return }
            self.setState {
                let main = self._seq == nil
                self._finishGroup()
                if main && self._played == self._plan.groups.count { _ = self._startCued(.automatically) }
            }
        })
        _enterSlide(forward: true)
        _focus.onKeyData = { [weak self] key in self?._key(key) ?? false }
        // Started from the ribbon by keyboard, the ring is still on the button: the show takes the keyboard.
        KeyboardTraversal.shared.release()
        _focus.requestFocus()
        // iPad: a hardware keyboard's keys reach the app only through a responder the host must claim; with no text
        // field in the show nothing claimed it, and G, the arrows and Esc never arrived. Again once a text box's
        // keyboard has gone (it goes a beat after focus leaves it).
        SoftKeyboard.claimHardwareKeys()
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
            guard let self, self.mounted else { return }
            SoftKeyboard.claimHardwareKeys()
        }
        if _w.presenter || _w.rehearse { _tickClock() }
        if !_w.presenter { _hideCursorSoon() }
    }

    override func dispose() {
        _stopMedia()
        _stopActionSound()
        SystemFontsNotifier.shared.removeListeners(owner: self)
        _controller.removeListeners(owner: self)
        _controller.dispose()
        _build.removeListeners(owner: self)
        _build.dispose()
        _focus.dispose()
        _w.images.onImageDecoded = _sourceDecoded
        hostSetMouseCursor?("basic")
        super.dispose()
    }

    // MARK: Moving

    func showSlide(_ index: Int) { _go(to: index, animate: false) }

    /// A new slide's animations: from the start going forward (playing a
    /// first group that starts by itself), all played coming back.
    private func _enterSlide(forward: Bool) {
        _build.stop()
        _playing = false
        _seq = nil
        _triggered = [:]
        _plan = _at < _order.count ? AnimationPlan(_w.deck.slides[_order[_at]].animations) : AnimationPlan([])
        _played = forward ? 0 : _plan.groups.count
        // Coming back, the slide's clips count as already started.
        _clipsCued = forward ? [] : Set(_currentClips.map(\.id))
        if forward && _plan.autoStart { _playGroup() }
        // A clip set to Automatically plays after the slide's last animation: at once with none.
        if forward && _plan.groups.isEmpty { _ = _startCued(.automatically) }
        _scheduleAutoAdvance()
    }

    /// Advance Slide "After": the show moves on by itself this many seconds after the slide arrives,
    /// once its animations have finished.
    private func _scheduleAutoAdvance() {
        _advanceGeneration += 1
        guard _at < _order.count, !_w.landing, !_w.rehearse, _w.deck.show.useTimings || _w.deck.show.kind == .kiosk,
              let after = _w.deck.slides[_order[_at]].transition.advanceAfter else { return }
        let gen = _advanceGeneration
        func fire(_ wait: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let self, self.mounted, self._advanceGeneration == gen else { return }
                if self._playing || self._controller.value < 1 { fire(0.25); return }
                self._go(to: self._at + 1, animate: true)
            }
        }
        fire(after)
    }

    private func _playGroup() {
        guard _played < _plan.groups.count else { return }
        let length = _plan.length(_played)
        guard length > 0 else { _played += 1; return }
        _seq = nil
        _playing = true
        _build.duration = .milliseconds(Int(length * 1000))
        _build.value = 0
        _build.forward()
    }

    /// A click on a trigger shape: its next group plays (one playing already finishes first).
    private func _playTrigger(_ shape: Int) {
        if _playing { _build.stop(); _finishGroup() }
        let done = _triggered[shape]?.played ?? 0
        guard done < (_plan.triggers[shape]?.count ?? 0) else { return }
        let length = _plan.length(trigger: shape, done)
        guard length > 0 else { _triggered[shape, default: .init()].played += 1; return }
        _seq = shape
        _playing = true
        _build.duration = .milliseconds(Int(length * 1000))
        _build.value = 0
        _build.forward()
    }

    /// The playing group is done: counted as played in its sequence.
    private func _finishGroup() {
        _playing = false
        if let t = _seq { _triggered[t, default: .init()].played += 1 } else { _played += 1 }
        _seq = nil
    }

    /// The trigger shape under a press with groups still to play, if any (the topmost shape there).
    private func _trigger(at p: Offset, size: Size) -> Int? {
        guard _at < _order.count, !_plan.triggers.isEmpty, let pt = _toSlide(p, size: size) else { return nil }
        for shape in _w.deck.slides[_order[_at]].shapes.reversed() where !shape.invisible {
            var q = pt
            if shape.rotation != 0 {
                let c = shape.frame.center, a = -shape.rotation * .pi / 180
                let dx = pt.dx - c.dx, dy = pt.dy - c.dy
                q = Offset(c.dx + dx * cos(a) - dy * sin(a), c.dy + dx * sin(a) + dy * cos(a))
            }
            guard shape.frame.contains(q) else { continue }
            guard let groups = _plan.triggers[shape.id] else { return nil }
            return (_triggered[shape.id]?.played ?? 0) < groups.count ? shape.id : nil
        }
        return nil
    }

    /// `back`: stepping back a slide, which arrives with its animations
    /// all played; any other move starts the slide from the beginning.
    private func _go(to target: Int, animate: Bool, back: Bool = false) {
        _stopMedia()
        // Loop continuously until Esc: past the last slide is the first again (kiosk always loops).
        let loops = !_w.landing && !_w.rehearse && (_w.deck.show.loop || _w.deck.show.kind == .kiosk) && !_order.isEmpty
        let t = _w.landing ? max(0, min(_order.count - 1, target))
            : (loops && target >= _order.count) ? 0 : max(0, min(_order.count, target))
        guard t != _at else { return }
        if _at < _order.count { _viewed.append(_at); if _viewed.count > 64 { _viewed.removeFirst() } }
        _hoverKey = nil
        _bankSlideTime()
        if _w.rehearse, t >= _order.count { _asking = true }
        _blank = nil
        // Another slide is seen whole: the zoom and the picker go.
        _zoom = 1
        _zoomPicking = false
        _panStart = nil
        _picking = false
        _seeAll = false
        let transition = t < _order.count ? _w.deck.slides[_order[t]].transition : SlideTransition()
        if animate, transition.kind != .none, _at < _order.count {
            _from = _at
            if transition.kind == .random { _randomKind = SlideTransition.Kind.randomPicks.randomElement() ?? .fade }
            _controller.duration = .milliseconds(Int(transition.duration * 1000))
            _controller.value = 0
            _controller.forward()
        } else {
            _from = nil
            _controller.value = 1
        }
        // The transition's sound starts with it (or stops the sound playing).
        if animate, t < _order.count {
            if transition.stopSound { _stopActionSound() }
            if let sound = transition.sound {
                _stopActionSound()
                _playActionSound(sound, loop: transition.loopSound)
            }
        }
        setState {
            _at = t
            _enterSlide(forward: !back)
        }
        _w.onSlideChanged?(t)
        if t < _order.count { _w.onShown?(_order[t]) }
    }

    /// What a finger's travel from `start` to `end` does in the show: a tap goes on as a click does, a swipe to the left goes
    /// on, a swipe to the right goes back, and anything between (a slow drift) does nothing.
    enum TouchStep: Equatable { case tap, next, previous, none }
    static func touchStep(from start: Offset, to end: Offset) -> TouchStep {
        let dx = end.dx - start.dx, dy = end.dy - start.dy
        if abs(dx) > 40 && abs(dx) > abs(dy) { return dx > 0 ? .previous : .next }
        return abs(dx) < 12 && abs(dy) < 12 ? .tap : .none
    }

    /// The controls a finger raises by holding (Back, End Show, Next), put away again after a few seconds or by a touch elsewhere.
    /// `fromHold`: raised by the finger that is still down, whose lifting must not also count as a tap.
    /// How long the controls stay up untouched (seconds); tests shorten it.
    nonisolated(unsafe) static var controlsHideDelay = 5.0

    private func _showControls(fromHold: Bool) {
        guard !_w.landing, !_w.presenter else { return }
        if fromHold { _controlsOpenedByThisTouch = true }
        setState { _controlsShown = true }
        _controlsGeneration += 1
        let gen = _controlsGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.controlsHideDelay) { [weak self] in
            // With a tool in hand the bar stays until put away (the corner button, or a touch with the arrow): it is
            // how the tool is changed, and a bar gone under a late tap made that tap a step.
            guard let self, self.mounted, self._controlsGeneration == gen, self._tool == .arrow else { return }
            self.setState { self._controlsShown = false }
        }
    }

    private func _hideControls() {
        _controlsGeneration += 1
        setState { _controlsShown = false }
    }

    private func _touchControls(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.maybeOf(context) ?? OfficeAppearance.theme(.light)
        func gap() -> Widget { SizedBox(width: 8, height: nil, child: nil) }
        func pill(_ text: String, _ action: @escaping () -> Void) -> Widget {
            SizedBox(key: ValueKey("show-bar-\(text)"), width: nil, height: 44,
                     child: ConstrainedBox(constraints: BoxConstraints(minWidth: 44), child: Button(onPressed: action, child: Text(text))))
        }
        var row: [Widget] = [
            pill("Back") { [weak self] in self?._previous(); self?._showControls(fromHold: false) },
            gap(),
            pill("End Show") { [weak self] in self?._end() },
            gap(),
            pill("Next") { [weak self] in self?._next(); self?._showControls(fromHold: false) },
        ]
        if _toolsAllowed {
            row += [gap(), pill("All Slides") { [weak self] in self?.setPicker(true) }, gap(),
                    _zoomButton(height: 44) { [weak self] in self?._showControls(fromHold: false) }]
            row.append(SizedBox(width: 20, height: nil, child: nil))
            row += _toolButtons(height: 44) { [weak self] in self?._showControls(fromHold: false) }
        }
        // The pointer resting on the bar keeps it up.
        return Positioned(left: 0, top: nil, right: 0, bottom: 28, child: Center(child: Listener(
            onPointerHover: { [weak self] _ in self?._showControls(fromHold: false) },
            child: DecoratedBox(
            decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                      border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1),
                                      borderRadius: BorderRadius.circular(10)),
            child: Padding(padding: EdgeInsets(left: 10, top: 8, right: 10, bottom: 8), child: Row(mainAxisSize: .min, children: row))))))
    }

    /// The button a finger always has (bottom left, 44 points): it raises the controls, or puts them away. It names the
    /// tool in hand, so a finger that armed the pen sees how to put it down.
    private func _touchHandle(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.maybeOf(context) ?? OfficeAppearance.theme(.light)
        let name: String? = switch _tool {
        case .arrow: nil
        case .laser: "Laser"
        case .pen: "Pen"
        case .highlighter: "Highlighter"
        case .eraser: "Eraser"
        }
        let label = Text(name.map { "\u{2022}\u{2022}\u{2022}  \($0)" } ?? "\u{2022}\u{2022}\u{2022}",
                         style: TextStyle(color: fluent.resources.textFillColorPrimary, fontSize: 15))
        return Positioned(left: 16, top: nil, right: nil, bottom: 16, child: Semantics(
            label: "Show controls", button: true, child: GestureDetector(
            onTap: { [weak self] in
                guard let self else { return }
                if self._controlsShown { self._hideControls() } else { self._showControls(fromHold: false) }
            }, behavior: .opaque,
            child: ConstrainedBox(key: ValueKey("show-controls"), constraints: BoxConstraints(minWidth: 44, minHeight: 44, maxHeight: 44),
                child: DecoratedBox(decoration: BoxDecoration(color: OfficeAppearance.surface(fluent).withValues(alpha: 0.8),
                                                              border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1),
                                                              borderRadius: BorderRadius.circular(22)),
                    child: Padding(padding: EdgeInsets(left: 12, top: 0, right: 12, bottom: 0), child: Center(widthFactor: 1, child: label)))))))
    }

    /// "Zoom": pressed, the next click zooms in there; while zoomed it reads "Zoom Out" and shows the whole slide again.
    private func _zoomButton(height: Double, after: @escaping () -> Void = {}) -> Widget {
        let press: () -> Void = { [weak self] in
            guard let self else { return }
            if self._zoom > 1 { self.resetZoom() } else { self.pickZoom() }
            after()
        }
        let text = Text(_zoom > 1 ? "Zoom Out" : "Zoom")
        return SizedBox(key: ValueKey("show-bar-Zoom"), width: nil, height: height, child: ConstrainedBox(constraints: BoxConstraints(minWidth: 44),
            child: _zoomPicking ? FilledButton(onPressed: press, child: text) : Button(onPressed: press, child: text)))
    }

    /// Laser, Pen, Highlighter, Eraser (the one in hand drawn filled; pressing it again puts it down) and the pen's colours.
    private func _toolButtons(height: Double, after: @escaping () -> Void = {}) -> [Widget] {
        func tool(_ name: String, _ t: ShowTool) -> Widget {
            let press: () -> Void = { [weak self] in
                guard let self else { return }
                self.setTool(self._tool == t ? .arrow : t)
                after()
            }
            return Padding(padding: EdgeInsets(left: 0, top: 0, right: 6, bottom: 0), child: SizedBox(key: ValueKey("show-bar-\(name)"), width: nil, height: height,
                child: ConstrainedBox(constraints: BoxConstraints(minWidth: 44),
                    child: _tool == t ? FilledButton(onPressed: press, child: Text(name)) : Button(onPressed: press, child: Text(name)))))
        }
        var out = [tool("Laser", .laser), tool("Pen", .pen), tool("Highlighter", .highlighter), tool("Eraser", .eraser)]
        for (name, color) in ShowInkStroke.penColors {
            let chosen = _tool == .pen && _penColor == color
            // A 24-point dot to see, in a target a finger can hit: as tall as the bar's buttons, and never under 44.
            let target = max(44, height)
            out.append(Semantics(label: "\(name) pen", button: true, child: GestureDetector(
                onTap: { [weak self] in self?.setPenColor(color); after() }, behavior: .opaque,
                child: SizedBox(key: ValueKey("show-pen-\(name)"), width: target, height: target, child: Center(child: SizedBox(width: 24, height: 24, child: DecoratedBox(
                    decoration: BoxDecoration(color: color, border: Border.all(color: chosen ? Color(0xFFFFFFFF) : Color(0xFF808080), width: chosen ? 3 : 1),
                                              borderRadius: BorderRadius.circular(12)), child: SizedBox(expand: ()))))))))
        }
        if _ink.values.contains(where: { !$0.isEmpty }) {
            out.append(Padding(padding: EdgeInsets(left: 6, top: 0, right: 0, bottom: 0), child: SizedBox(key: ValueKey("show-bar-Erase All on Slide"), width: nil, height: height,
                child: Button(onPressed: { [weak self] in self?.eraseSlideInk(); after() }, child: Text("Erase All on Slide")))))
        }
        return out
    }

    /// A press that is not a swipe: a link or a clip under it takes it, otherwise it goes on a step (a right button goes back).
    /// `position` is in the show's own box (in the presenter view, the current-slide pane, not the whole window).
    private func _press(at position: Offset, size: Size?, secondary: Bool) {
        if _askingInk { return }
        if !secondary, let size, _tool.draws { _inkDown(position, size: size); return }
        // "Zoom" pressed: this click zooms in on the point under it.
        if _zoomPicking, let size {
            if !secondary, let pt = _slidePoint(position, size: size) { zoomIn(at: pt) } else { setState { _zoomPicking = false } }
            return
        }
        if !secondary, let size, let a = _action(at: position, size: size), let l = a.click,
           _act(l, extra: a.extras?.click, rect: a.rect) { return }
        if !secondary, let size, let clip = _clip(at: position, size: size) { _toggleMedia(clip); return }
        if !secondary, let size, let t = _trigger(at: position, size: size) { setState { _playTrigger(t) }; return }
        // Zoomed in, a click is for links and clips: the right button steps back out, and nothing moves the show on.
        if _zoom > 1 { if secondary { zoomOut() }; return }
        if _w.landing { _pointerStart = position }
        else if secondary { _previous() } else { _next(click: true) }
    }

    /// `click`: a mouse click, which a slide set not to advance on a click ignores (keys still move on).
    func _pressNext(click: Bool = false) { setState {}; _next(click: click) }

    private func _next(click: Bool = false) {
        if _at >= _order.count { _end(); return }
        if click, _w.deck.show.kind == .kiosk { return }
        if click, !_w.deck.slides[_order[_at]].transition.advanceOnClick { return }
        // A transition still running finishes at once on the next press;
        // so does a group of animations.
        if _controller.value < 1 { _controller.value = 1; return }
        if _playing {
            _build.stop()
            setState { _finishGroup() }
            return
        }
        if _played < _plan.groups.count {
            setState { _playGroup() }
            return
        }
        // A clip In Click Sequence takes the click after the slide's animations.
        if _startCued(.inSequence) { setState {}; return }
        _go(to: _at + 1, animate: true)
    }

    private func _previous() {
        if _at < _order.count, _playing, _seq != nil {
            _build.stop()
            setState { _finishGroup() }
            return
        }
        if _at < _order.count, _played > 0 || _playing {
            _build.stop()
            setState {
                if !_playing { _played -= 1 }
                _playing = false
            }
            return
        }
        _go(to: _at - 1, animate: false, back: true)
    }

    // MARK: Ink and laser

    /// A kiosk and the landing page's show take no pen: they answer to nothing but moving on.
    private var _toolsAllowed: Bool { !_w.landing && _w.deck.show.kind != .kiosk }

    /// The size of the show's own box (in the presenter view, the current-slide pane).
    /// The show's own box in window coordinates (in the presenter view, the current-slide pane).
    var _showRect: Rect? {
        guard let box = _showKey.currentContext?.findRenderObject() as? RenderBox else { return nil }
        let o = box.localToGlobal(.zero)
        return Rect.fromLTWH(o.dx, o.dy, box.size.width, box.size.height)
    }

    /// A window point in the show's own box, with that box's size.
    func _local(_ global: Offset) -> (Offset, Size)? {
        guard let box = _showKey.currentContext?.findRenderObject() as? RenderBox else { return nil }
        return (box.globalToLocal(global), box.size)
    }

    /// A second finger landed while one was drawing: the stroke it began goes (it was the start of a gesture, not ink).
    private func _cancelStroke() {
        guard _drawing, _tool != .eraser, _at < _order.count else { _drawing = false; return }
        _drawing = false
        setState { _ = _ink[_order[_at]]?.popLast(); _inkRevision += 1 }
    }

    /// The slide letterboxed in a box of `size`: pixels to a point, and the slide's frame in the box (whole pixels, as painted).
    private func _fit(_ size: Size) -> (k: Double, box: Rect) {
        let s = _w.deck.slideSize
        let k = min(size.width / s.width, size.height / s.height)
        let w = (s.width * k).rounded(), h = (s.height * k).rounded()
        return (k, Rect.fromLTWH(((size.width - w) / 2).rounded(), ((size.height - h) / 2).rounded(), w, h))
    }

    /// A point in the show's box as slide points, through the zoom (anywhere, on the slide or not).
    func _toSlide(_ p: Offset, size: Size) -> Offset? {
        let (k, box) = _fit(size)
        guard k > 0 else { return nil }
        guard _zoom > 1 else { return Offset((p.dx - box.left) / k, (p.dy - box.top) / k) }
        return Offset(_zoomCenter.dx + (p.dx - box.center.dx) / (k * _zoom), _zoomCenter.dy + (p.dy - box.center.dy) / (k * _zoom))
    }

    /// A rectangle in slide points as it shows in the box, through the zoom.
    private func _toBox(_ r: Rect, size: Size) -> Rect {
        let (k, box) = _fit(size)
        guard _zoom > 1 else { return Rect.fromLTWH(box.left + r.left * k, box.top + r.top * k, r.width * k, r.height * k) }
        let z = k * _zoom
        return Rect.fromLTWH(box.center.dx + (r.left - _zoomCenter.dx) * z, box.center.dy + (r.top - _zoomCenter.dy) * z, r.width * z, r.height * z)
    }

    // MARK: Zoom

    /// The view's middle kept so the zoomed view stays on the slide.
    private func _clampCenter(_ c: Offset, zoom z: Double) -> Offset {
        let s = _w.deck.slideSize
        let hw = s.width / (2 * z), hh = s.height / (2 * z)
        return Offset(max(hw, min(s.width - hw, c.dx)), max(hh, min(s.height - hh, c.dy)))
    }

    /// Zooms in twice as close (up to four times), on `point` (slide points) or on the middle of what shows now.
    func zoomIn(at point: Offset? = nil) {
        guard _toolsAllowed, _at < _order.count else { return }
        let s = _w.deck.slideSize
        let z = min(4, _zoom * 2)
        let c = point ?? (_zoom > 1 ? _zoomCenter : Offset(s.width / 2, s.height / 2))
        setState {
            _zoom = z
            _zoomCenter = _clampCenter(c, zoom: z)
            _zoomPicking = false
        }
    }

    /// Half as close; at the whole slide the zoom is off.
    func zoomOut() {
        guard _zoom > 1 else { return }
        setState {
            _zoom = _zoom / 2 <= 1 ? 1 : _zoom / 2
            _zoomCenter = _clampCenter(_zoomCenter, zoom: _zoom)
        }
    }

    func resetZoom() { setState { _zoom = 1; _zoomPicking = false; _panStart = nil } }

    /// "Zoom": the next click zooms in on the point clicked (pressing it again, or Esc, lets it go).
    func pickZoom() {
        guard _toolsAllowed else { return }
        if _tool != .arrow { setTool(.arrow) }
        setState { _zoomPicking.toggle() }
    }

    /// A drag while zoomed moves the view with the pointer.
    private func _pan(to p: Offset, size: Size) {
        guard var start = _panStart else { return }
        let d = p - start.at
        if !start.moved, d.distance < 4 { return }
        start.moved = true
        _panStart = start
        let k = _fit(size).k * _zoom
        setState { _zoomCenter = _clampCenter(Offset(start.center.dx - d.dx / k, start.center.dy - d.dy / k), zoom: _zoom) }
    }

    // MARK: Slide picker

    /// The picker is open: over the show, or in the presenter view's pane.
    var _pickerOpen: Bool { _w.presenter ? _seeAll : _picking }

    /// Opens the picker on the slide showing, or closes it.
    func setPicker(_ open: Bool) {
        guard _toolsAllowed || _w.presenter, !_order.isEmpty else { return }
        setState {
            if _w.presenter { _seeAll = open } else { _picking = open }
            _pickAt = max(0, min(_order.count - 1, _at))
        }
    }

    /// Goes to the slide at `pos` in the show's order and closes the picker.
    func pick(_ pos: Int) {
        guard pos >= 0, pos < _order.count else { return }
        setPicker(false)
        _focus.requestFocus()
        _go(to: pos, animate: false)
    }

    /// How many thumbnails make a row of the picker (the up and down arrows move by a row).
    private func _pickerColumns(thumb: Double) -> Int {
        guard let box = _gridKey.currentContext?.findRenderObject() as? RenderBox else { return 1 }
        return max(1, Int((box.size.width + 12) / (thumb + 12)))
    }

    private var _pickerThumb: Double { _w.presenter ? 190 : 240 }

    /// The picker's keys: the arrows choose, Enter goes, Esc or G closes; nothing else moves the show behind it.
    private func _pickerKey(_ named: NamedKey, logical: Int64) {
        let cols = _pickerColumns(thumb: _pickerThumb)
        var at = _pickAt
        switch named {
        case .left: at -= 1
        case .right: at += 1
        case .up: at -= cols
        case .down: at += cols
        case .home: at = 0
        case .end: at = _order.count - 1
        case .enter: pick(_pickAt); return
        case .escape: setPicker(false); return
        default:
            if KeyChordTracker.letter(logical) == "g" { setPicker(false) }
            return
        }
        at = max(0, min(_order.count - 1, at))
        if at != _pickAt { setState { _pickAt = at } }
    }

    /// Every slide of the show's order as a thumbnail with its number; the one chosen is outlined, a click goes there.
    private func _slideGrid(thumb: Double, label color: Color, chosen: Color) -> Widget {
        let deck = _w.deck
        let th = thumb * deck.slideSize.height / deck.slideSize.width
        return SingleChildScrollView(child: SizedBox(key: _gridKey, width: .infinity, height: nil, child: Wrap(spacing: 12, runSpacing: 12,
            children: _order.enumerated().map { pos, i in
                let picked = pos == _pickAt
                return Semantics(label: "Slide \(i + 1)", button: true, child: Listener(onPointerDown: { [weak self] _ in self?.pick(pos) },
                    child: SizedBox(width: thumb, height: th + 22, child: Column(crossAxisAlignment: .start, children: [
                        DecoratedBox(decoration: BoxDecoration(border: Border.all(color: picked ? chosen : Color(0x00000000), width: 3)),
                            child: SizedBox(width: thumb, height: th, child: Padding(padding: EdgeInsets(all: 3), child: ClipRect(child: CustomPaint(
                                painter: SlidePainter(slide: deck.slides[i], theme: deck.theme, slideSize: deck.slideSize,
                                                      revision: deck.revision, cache: _cache, placeholders: false),
                                child: SizedBox(expand: ())))))),
                        Text("\(i + 1)", style: Flutter.TextStyle(color: pos == _at || picked ? chosen : color, fontSize: 13, fontFamily: OfficeFonts.sans)),
                    ]))))
            })))
    }

    /// The picker over the show: dark, the slides in rows.
    private func _pickerOverlay() -> Widget {
        Positioned(left: 0, top: 0, right: 0, bottom: 0, child: ColoredBox(color: Color(0xF0181818), child: Padding(
            padding: EdgeInsets(left: 40, top: 28, right: 40, bottom: 28), child: Column(crossAxisAlignment: .stretch, children: [
                Row(children: [
                    Expanded(child: Text("All slides", style: Flutter.TextStyle(color: Color(0xFFFFFFFF), fontSize: 22, fontFamily: OfficeFonts.sans))),
                    Button(onPressed: { [weak self] in self?.setPicker(false) }, child: Text("Close")),
                ]),
                SizedBox(width: nil, height: 16, child: nil),
                Expanded(child: _slideGrid(thumb: _pickerThumb, label: Color(0xFFBBBBBB), chosen: Color(0xFFFFFFFF))),
            ]))))
    }

    /// A point in the show's box as slide points; nil off the slide unless `clamp`, which pins it to the edge.
    func _slidePoint(_ p: Offset, size: Size, clamp: Bool = false) -> Offset? {
        let deck = _w.deck
        guard var pt = _toSlide(p, size: size) else { return nil }
        let inside = pt.dx >= 0 && pt.dy >= 0 && pt.dx <= deck.slideSize.width && pt.dy <= deck.slideSize.height
        if !inside {
            guard clamp else { return nil }
            pt = Offset(max(0, min(deck.slideSize.width, pt.dx)), max(0, min(deck.slideSize.height, pt.dy)))
        }
        return pt
    }

    func setTool(_ tool: ShowTool) {
        guard tool == .arrow || _toolsAllowed else { return }
        _drawing = false
        setState { _tool = tool; _laser = nil }
        _hideCursorSoon()
    }

    func setPenColor(_ color: Color) {
        setState { _penColor = color; if _tool != .pen { _tool = .pen } }
        _hideCursorSoon()
    }

    /// E: the ink on this slide goes.
    func eraseSlideInk() {
        guard _at < _order.count, _ink[_order[_at]]?.isEmpty == false else { return }
        setState { _ink[_order[_at]] = nil; _inkRevision += 1 }
    }

    var hasInk: Bool { _ink.values.contains { !$0.isEmpty } }

    /// A press with the pen, highlighter or eraser, at a point in the show's box.
    func _inkDown(_ p: Offset, size: Size) {
        guard _at < _order.count, let pt = _slidePoint(p, size: size) else { return }
        _drawing = true
        if _tool == .eraser { _erase(at: pt); return }
        let hi = _tool == .highlighter
        setState {
            _ink[_order[_at], default: []].append(ShowInkStroke(
                points: [pt], color: hi ? ShowInkStroke.highlighterColor : _penColor,
                width: hi ? ShowInkStroke.highlighterWidth : ShowInkStroke.penWidth, highlighter: hi))
            _inkRevision += 1
        }
    }

    func _inkMove(_ p: Offset, size: Size) {
        guard _drawing, _at < _order.count, let pt = _slidePoint(p, size: size, clamp: true) else { return }
        if _tool == .eraser { _erase(at: pt); return }
        let i = _order[_at]
        guard var strokes = _ink[i], var last = strokes.popLast(), let end = last.points.last,
              (end - pt).distance >= 0.5 else { return }
        last.points.append(pt)
        strokes.append(last)
        setState { _ink[i] = strokes; _inkRevision += 1 }
    }

    func _inkUp() { _drawing = false }

    private func _erase(at pt: Offset) {
        let i = _order[_at]
        guard let strokes = _ink[i] else { return }
        let kept = strokes.filter { !$0.touches(pt, radius: 6) }
        if kept.count != strokes.count { setState { _ink[i] = kept; _inkRevision += 1 } }
    }

    /// The pointer over the show with the laser up: the spot follows it, and goes when it leaves the slide.
    func _pointLaser(_ p: Offset?, size: Size) {
        guard _tool == .laser else { return }
        let pt = p.flatMap { _slidePoint($0, size: size) }
        if pt != _laser { setState { _laser = pt } }
    }

    /// Every way out of the show comes here: ink drawn asks first whether to keep it, then a rehearsal asks about its times.
    func _end() {
        if hasInk, !_askingInk, _toolsAllowed {
            _drawing = false
            setState { _askingInk = true; _tool = .arrow; _laser = nil }
            hostSetMouseCursor?("basic")
            return
        }
        _w.rehearse ? _finishRehearsal() : _w.onEnd()
    }

    /// Keep: every stroke becomes a freeform on its slide (one undo takes them all off). Discard: the slides stay as they were.
    func keepShowInk(_ keep: Bool) {
        if keep { _w.deck.keepInk(_ink) }
        _ink = [:]
        _askingInk = false
        _inkRevision += 1
        _w.rehearse ? _finishRehearsal() : _w.onEnd()
    }

    private func _inkQuestion(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        return Center(child: DecoratedBox(
            decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                      border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1),
                                      borderRadius: BorderRadius.circular(8)),
            child: Padding(padding: EdgeInsets(all: 24), child: Column(mainAxisSize: .min, crossAxisAlignment: .start, children: [
                Text("Keep your ink annotations?", style: fluent.typography.bodyStrong),
                SizedBox(width: nil, height: 6, child: nil),
                Text("Kept ink stays on the slides as drawings you can move or delete."),
                SizedBox(width: nil, height: 16, child: nil),
                Row(mainAxisSize: .min, children: [
                    FilledButton(onPressed: { [weak self] in self?.keepShowInk(true) }, child: Text("Keep")),
                    SizedBox(width: 8, height: nil, child: nil),
                    Button(onPressed: { [weak self] in self?.keepShowInk(false) }, child: Text("Discard")),
                ]),
            ]))))
    }

    // MARK: Media

    /// The clip under a click, if any (clips inserted in this editor: a file's own are kept opaque).
    private func _clip(at p: Offset, size: Size) -> SlideShape? {
        guard _at < _order.count else { return nil }
        let slide = _w.deck.slides[_order[_at]]
        guard let pt = _toSlide(p, size: size) else { return nil }
        return slide.shapes.reversed().first { $0.media != nil && !$0.invisible && $0.frame.contains(pt) }
    }

    /// A click on a clip: first click plays it, the next pauses, then resumes.
    private func _toggleMedia(_ shape: SlideShape) {
        guard let clip = shape.media else { return }
        if let player = _players[shape.id] {
            if player.status == .playing || player.status == .loading { player.pause() } else { player.play() }
            setState {}
            return
        }
        #if !os(WASI)
        guard let player = makeMediaPlayer() else { return }
        #if os(iOS)
        // (An app has no home directory to cache in: the sandbox's temporary folder holds the clip while it plays.)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("starling-office-media")
        #else
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/starling-office/media")
        #endif
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("clip-\(shape.id).\(clip.fileExtension)")
        guard (try? clip.data.write(to: file)) != nil else { return }
        _players[shape.id] = player
        player.open(url: file.absoluteString)
        _pollMedia()
        #endif
    }

    private var _currentClips: [SlideShape] {
        guard _at < _order.count else { return [] }
        return _w.deck.slides[_order[_at]].shapes.filter { $0.media != nil }
    }

    /// Starts the slide's clips set to `start` that have not started yet; false when there were none.
    private func _startCued(_ start: MediaPlayback.Start) -> Bool {
        let due = _currentClips.filter { $0.media?.playback.start == start && !_clipsCued.contains($0.id) }
        for c in due {
            _clipsCued.insert(c.id)
            if _players[c.id] == nil { _toggleMedia(c) }
        }
        return !due.isEmpty
    }

    /// Hide While Not Playing: such a clip is drawn only while it has a player.
    var hiddenClips: [Int] {
        _currentClips.filter { $0.media?.playback.hideWhenStopped == true && _players[$0.id] == nil }.map(\.id)
    }

    /// The Playback tab's settings on an open player: the trimmed start, the volume with its fades, and what
    /// happens at the trimmed end (loop, rewind, or stop on the last frame).
    private func _applyPlayback(_ id: Int, _ player: MediaPlayer) {
        guard let p = _currentClips.first(where: { $0.id == id })?.media?.playback else { return }
        let duration = player.duration
        guard duration > 0 else { return }
        let start = Double(p.trimStart) / 1000, end = max(start, duration - Double(p.trimEnd) / 1000)
        if !_trimSought.contains(id) {
            _trimSought.insert(id)
            if start > 0 { player.seek(to: start) }
        }
        let pos = player.position
        var v = p.mute ? 0 : min(1, Double(p.volume) / 100000)
        if p.fadeIn > 0 { v *= min(1, max(0, (pos - start) / (Double(p.fadeIn) / 1000))) }
        if p.fadeOut > 0 { v *= min(1, max(0, (end - pos) / (Double(p.fadeOut) / 1000))) }
        if player.volume != v { player.volume = v }
        let atEnd = player.status == .ended || (player.status == .playing && p.trimEnd > 0 && pos >= end)
        guard atEnd else { return }
        if p.loop {
            player.seek(to: start)
            player.play()
        } else {
            player.pause()
            if p.rewind {
                player.seek(to: start)
                _videoFrames[id] = nil
            }
        }
    }

    private func _stopMedia() {
        _mediaGeneration += 1
        for (_, p) in _players { p.stop() }
        _players = [:]
        _trimSought = []
        _videoFrames = [:]
        _decoding = []
    }

    /// Pulls due frames about thirty times a second while a clip is open.
    private func _pollMedia() {
        _mediaGeneration += 1
        let gen = _mediaGeneration
        func tick() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.033) { [weak self] in
                guard let self, self.mounted, self._mediaGeneration == gen, !self._players.isEmpty else { return }
                for (id, player) in self._players {
                    self._applyPlayback(id, player)
                    guard let f = player.pollFrame(), !self._decoding.contains(id) else { continue }
                    self._decoding.insert(id)
                    decodeImageFromPixels(f.pixels, width: f.width, height: f.height, format: .rgba8888, callback: { [weak self] image in
                        DispatchQueue.main.async {
                            guard let self, self.mounted, self._mediaGeneration == gen else { return }
                            self._decoding.remove(id)
                            self.setState { self._videoFrames[id] = image; self._frameSerial &+= 1 }
                        }
                    })
                }
                tick()
            }
        }
        tick()
    }

    // MARK: Links

    /// The link under a click: the shape's own, else the one on the text run there.
    /// The actions under a point of the show: the shape's own, else the text run's.
    struct ShowAction: Equatable {
        var click: String? = nil
        var hover: String? = nil
        var extras: LinkExtras? = nil
        /// The shape (and run) it belongs to, so a mouse-over acts once on entering it.
        var key = ""
        /// The shape's frame in the show's own pixels, for Highlight click.
        var rect = Rect.fromLTWH(0, 0, 0, 0)
    }

    private func _action(at p: Offset, size: Size) -> ShowAction? {
        guard _at < _order.count else { return nil }
        let deck = _w.deck, slide = deck.slides[_order[_at]]
        guard let pt = _toSlide(p, size: size) else { return nil }
        guard pt.dx >= 0, pt.dy >= 0, pt.dx <= deck.slideSize.width, pt.dy <= deck.slideSize.height else { return nil }
        for shape in slide.shapes.reversed() where !shape.invisible {
            var q = pt
            if shape.rotation != 0 {
                let c = shape.frame.center, a = -shape.rotation * .pi / 180
                let dx = pt.dx - c.dx, dy = pt.dy - c.dy
                q = Offset(c.dx + dx * cos(a) - dy * sin(a), c.dy + dx * sin(a) + dy * cos(a))
            }
            guard shape.frame.contains(q) else { continue }
            let rect = _toBox(shape.frame, size: size)
            if (shape.link?.isEmpty == false) || (shape.hoverLink?.isEmpty == false) {
                return ShowAction(click: shape.link, hover: shape.hoverLink, extras: shape.linkExtras, key: "\(shape.id)", rect: rect)
            }
            guard let text = shape.text, let layout = _cache.layout(shape, pxPerPt: 1) else { continue }
            let lp = Offset(q.dx - shape.frame.left - shape.drawInsets.left, q.dy - shape.frame.top - _cache.textTop(shape, pxPerPt: 1))
            let pos = layout.position(at: lp, text.document)
            let para = text.document.paragraphs[pos.paragraph]
            guard !para.text.isEmpty else { continue }
            let style = para.style(at: min(pos.offset, para.text.count - 1))
            if (style.link?.isEmpty == false) || (style.hoverLink?.isEmpty == false) {
                return ShowAction(click: style.link, hover: style.hoverLink, key: "\(shape.id)/\(pos.paragraph)/\(style.link ?? "")|\(style.hoverLink ?? "")",
                                  rect: rect)
            }
        }
        return nil
    }

    /// An action's sound, stop-sound and highlight, then its link. False when the show does nothing with it (the click
    /// then advances as a click on the slide does).
    private func _act(_ link: String, extra: ActionExtra?, rect: Rect) -> Bool {
        let e = extra ?? ActionExtra()
        if e.stopSound || e.sound != nil { _stopActionSound() }
        if let sound = e.sound { _playActionSound(sound) }
        if e.highlight { _flashHighlight(rect) }
        if link == SlideLinks.noAction { return !e.isEmpty }
        return _follow(link) || !e.isEmpty
    }

    /// The pointer moved over the show: the hand over an action, and a mouse-over action acts once on entering its shape.
    func _hover(at p: Offset, size: Size) {
        let a = _action(at: p, size: size)
        let key = a?.key
        let entered = key != _hoverKey
        _hoverKey = key
        if a != nil { _cursorGeneration += 1; hostSetMouseCursor?("click") } else { _hideCursorSoon() }
        guard entered, let a, let l = a.hover else { return }
        _ = _act(l, extra: a.extras?.hover, rect: a.rect)
    }

    private func _playActionSound(_ sound: ActionSound, loop: Bool = false) {
        actionSoundsPlayed.append(sound.name)
        _soundGeneration += 1
        #if !os(WASI)
        guard let player = makeMediaPlayer() else { return }
        #if os(iOS)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("starling-office-media")
        #else
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/starling-office/media")
        #endif
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = sound.name.split(separator: ".").last.map(String.init) ?? "wav"
        let file = dir.appendingPathComponent("action-\(sound.data.count)-\(sound.data.hashValue & 0xffffff).\(ext)")
        guard (try? sound.data.write(to: file)) != nil else { return }
        _actionPlayer = player
        player.open(url: file.absoluteString)
        player.play()
        if loop { _loopSound(_soundGeneration) }
        #endif
    }

    /// A looping transition sound: started again each time it ends, until another sound starts or it is stopped.
    private func _loopSound(_ generation: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.mounted, self._soundGeneration == generation, let player = self._actionPlayer else { return }
            if player.status == .ended {
                player.seek(to: 0)
                player.play()
            }
            self._loopSound(generation)
        }
    }

    private func _stopActionSound() {
        _soundGeneration += 1
        _actionPlayer?.stop()
        _actionPlayer = nil
    }

    private func _flashHighlight(_ rect: Rect) {
        _highlightGeneration += 1
        let gen = _highlightGeneration
        setState { _highlight = rect }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.mounted, self._highlightGeneration == gen else { return }
            self.setState { self._highlight = nil }
        }
    }

    /// Follows a link; false when it is not one the show acts on (the click then advances).
    private func _follow(_ link: String) -> Bool {
        let deck = _w.deck
        func show(_ slideIndex: Int) {
            if !_order.contains(slideIndex) { _order.insert(slideIndex, at: min(_at + 1, _order.count)); _go(to: _at + 1, animate: false); return }
            _go(to: _order.firstIndex(of: slideIndex)!, animate: false)
        }
        if link.hasPrefix("slide:") {
            let key = String(link.dropFirst(6))
            guard let i = deck.slides.firstIndex(where: { ($0.sourcePart ?? "new:\($0.id)") == key }) else { return false }
            show(i); return true
        }
        if link.hasPrefix("action:") {
            let a = link.dropFirst(7)
            if a.hasSuffix("jump=nextslide") { _go(to: _at + 1, animate: true) }
            else if a.hasSuffix("jump=previousslide") { _go(to: _at - 1, animate: false, back: true) }
            else if a.hasSuffix("jump=firstslide") { _go(to: 0, animate: false) }
            else if a.hasSuffix("jump=lastslide") { _go(to: max(0, _order.count - 1), animate: false) }
            else if a.hasSuffix("jump=endshow") { _end() }
            else if a.hasSuffix("jump=lastslideviewed") {
                guard let back = _viewed.last, back < _order.count else { return true }
                _go(to: back, animate: false, back: true)
            } else if let outside = SlideLinks.split(link) {
                // Other File opens with the system (a file URL); Run program is kept in the file but never run here.
                guard outside.action == SlideLinks.file, outside.target.lowercased().hasPrefix("file://") else { return true }
                hostOpenURL?(outside.target)
            } else { return false }
            return true
        }
        let lower = link.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:") else { return false }
        hostOpenURL?(link)
        return true
    }

    // MARK: Input

    private func _key(_ key: KeyData) -> Bool {
        if _chords.track(key) { return false }
        guard key.type == .down || key.type == .repeat else { return true }
        let named = KeyChordTracker.named(key.logical)
        // Esc at "keep the new timings?" is No: the show ends and the old timings stay.
        if _asking, named == .escape { keepRehearsedTimes(false); return true }
        // "Keep your ink?": Enter keeps it, Esc discards it, nothing else moves the show.
        if _askingInk {
            if named == .enter { keepShowInk(true) } else if named == .escape { keepShowInk(false) }
            return true
        }
        if _pickerOpen { _pickerKey(named, logical: key.logical); return true }
        if _toolsAllowed || _w.presenter, !_chords.primary, KeyChordTracker.letter(key.logical) == "g" { setPicker(true); return true }
        // + (or =) zooms in, - zooms out (the keypad's too).
        if _toolsAllowed, !_chords.primary {
            switch key.logical {
            case 0x2B, 0x3D, 0xFFAB: zoomIn(); return true
            case 0x2D, 0xFFAD: zoomOut(); return true
            default: break
            }
        }
        if _chords.primary, _toolsAllowed, let letter = KeyChordTracker.letter(key.logical) {
            switch letter {
            case "l": setTool(_tool == .laser ? .arrow : .laser); return true
            case "p": setTool(_tool == .pen ? .arrow : .pen); return true
            case "i": setTool(_tool == .highlighter ? .arrow : .highlighter); return true
            case "e": setTool(_tool == .eraser ? .arrow : .eraser); return true
            case "a": setTool(.arrow); return true
            default: break
            }
        }
        if let letter = KeyChordTracker.letter(key.logical), !_chords.primary {
            switch letter {
            case "b": setState { _blank = _blank == nil ? Color(0xFF000000) : nil }; return true
            case "w": setState { _blank = _blank == nil ? Color(0xFFFFFFFF) : nil }; return true
            case "n": _next(); return true
            case "p": _previous(); return true
            case "e" where _toolsAllowed: eraseSlideInk(); return true
            default: break
            }
        }
        if key.logical >= 0x30 && key.logical <= 0x39 {
            _digits.append(Character(UnicodeScalar(UInt8(key.logical))))
            return true
        }
        switch named {
        // Esc first puts a pen or the laser down, then lets go of a zoom; with the arrow on the whole slide it ends the show.
        case .escape:
            if _tool != .arrow { setTool(.arrow) } else if _zoomPicking || _zoom > 1 { resetZoom() } else { _end() }
        case _ where !_w.landing && _w.deck.show.kind == .kiosk: break   // a kiosk answers to Esc alone
        case .enter:
            if let n = Int(_digits), n >= 1 {
                _digits = ""
                if let at = _order.firstIndex(of: n - 1) { _go(to: at, animate: false) }
            } else {
                _next()
            }
        case .right, .down, .pageDown: _next()
        case .left, .up, .pageUp, .backspace: _previous()
        case .home: _go(to: 0, animate: false)
        case .end: _go(to: _order.count - 1, animate: false)
        default:
            if key.logical == 0x20 { _next() }
        }
        _digits = named == .enter ? "" : _digits
        return true
    }

    /// The pointer hides after two seconds still, as in PowerPoint's show.
    private func _hideCursorSoon() {
        if _w.landing { return }
        // A pen keeps a cross to draw with; the laser's spot is the pointer.
        if _tool != .arrow { _cursorGeneration += 1; hostSetMouseCursor?(_tool == .laser ? "none" : "precise"); return }
        _cursorGeneration += 1
        let gen = _cursorGeneration
        hostSetMouseCursor?("basic")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.mounted, self._cursorGeneration == gen else { return }
            hostSetMouseCursor?("none")
        }
    }

    // MARK: Rehearse Timings

    private var _slideElapsed: Double { _slideBanked + (_slideSince.map { Date().timeIntervalSince($0) } ?? 0) }
    private var _rehearsedTotal: Double {
        let leaving = _at < _order.count ? _order[_at] : -1
        return _rehearsed.filter { $0.key != leaving }.values.reduce(0, +) + (leaving >= 0 ? _slideElapsed : 0)
    }

    /// The slide being left keeps the time it was on screen; the next one starts at zero.
    private func _bankSlideTime() {
        guard _w.rehearse else { return }
        if _at < _order.count { _rehearsed[_order[_at]] = _slideElapsed }
        _slideBanked = 0
        _slideSince = Date()
    }

    private func _finishRehearsal() {
        guard !_asking else { return }
        _bankSlideTime()
        setState { _asking = true }
    }

    func keepRehearsedTimes(_ keep: Bool) {
        if keep { _w.deck.applyRehearsal(_rehearsed) }
        _w.onEnd()
    }

    private func _rehearseBar(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        func clock(_ t: Double) -> String {
            let n = Int(t)
            return n >= 3600 ? "\(n / 3600):\(n % 3600 / 60 < 10 ? "0" : "")\(n % 3600 / 60):\(n % 60 < 10 ? "0" : "")\(n % 60)"
                : "\(n / 60):\(n % 60 < 10 ? "0" : "")\(n % 60)"
        }
        func gap() -> Widget { SizedBox(width: 8, height: nil, child: nil) }
        if _asking {
            return Center(child: DecoratedBox(
                decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                          border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1),
                                          borderRadius: BorderRadius.circular(8)),
                child: Padding(padding: EdgeInsets(all: 24), child: Column(mainAxisSize: .min, crossAxisAlignment: .start, children: [
                    Text("The slide show lasted \(clock(_rehearsed.values.reduce(0, +))).", style: fluent.typography.bodyStrong),
                    SizedBox(width: nil, height: 6, child: nil),
                    Text("Do you want to keep the new slide timings?"),
                    SizedBox(width: nil, height: 16, child: nil),
                    Row(mainAxisSize: .min, children: [
                        FilledButton(onPressed: { [weak self] in self?.keepRehearsedTimes(true) }, child: Text("Yes")),
                        gap(),
                        Button(onPressed: { [weak self] in self?.keepRehearsedTimes(false) }, child: Text("No")),
                    ]),
                ]))))
        }
        let paused = _slideSince == nil
        return Positioned(left: 12, top: 12, right: nil, bottom: nil, child: DecoratedBox(
            decoration: BoxDecoration(color: OfficeAppearance.surface(fluent),
                                      border: Border.all(color: fluent.resources.controlStrokeColorDefault, width: 1),
                                      borderRadius: BorderRadius.circular(6)),
            child: Padding(padding: EdgeInsets(left: 10, top: 6, right: 10, bottom: 6), child: Row(mainAxisSize: .min, children: [
                Button(onPressed: { [weak self] in self?._next() }, child: Text("Next")),
                gap(),
                Button(onPressed: { [weak self] in
                    guard let self else { return }
                    self.setState {
                        if let since = self._slideSince { self._slideBanked += Date().timeIntervalSince(since); self._slideSince = nil }
                        else { self._slideSince = Date() }
                    }
                }, child: Text(paused ? "Resume" : "Pause")),
                gap(),
                Text(clock(_slideElapsed)),
                gap(),
                Button(onPressed: { [weak self] in self?.setState { self?._slideBanked = 0; self?._slideSince = Date() } }, child: Text("Repeat")),
                gap(),
                Text("Total \(clock(_rehearsedTotal))"),
            ]))))
    }

    // MARK: Presenter view

    /// Redraw once a second for the timer and the clock.
    private func _tickClock() {
        _clockGeneration += 1
        let gen = _clockGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.mounted, self._clockGeneration == gen else { return }
            self.setState {}
            self._tickClock()
        }
    }

    private var _elapsed: Double {
        _timerBanked + (_timerSince.map { Date().timeIntervalSince($0) } ?? 0)
    }

    private func _presenterView(_ context: any BuildContext, show: Widget) -> Widget {
        let deck = _w.deck
        let white = Color(0xFFF2F2F2), dim = Color(0xFFA8A8A8)
        let font = OfficeFonts.sans
        func label(_ s: String, _ size: Double, _ color: Color) -> Widget {
            Text(s, style: Flutter.TextStyle(color: color, fontSize: size, fontFamily: font))
        }
        let nextIndex = _at + 1 < _order.count ? _order[_at + 1] : nil
        let next: Widget = nextIndex.map { i in
            AspectRatio(aspectRatio: deck.slideSize.width / deck.slideSize.height, child: ClipRect(child: CustomPaint(
                painter: SlidePainter(slide: deck.slides[i], theme: deck.theme, slideSize: deck.slideSize,
                                      revision: deck.revision, cache: _cache, placeholders: false),
                child: SizedBox(expand: ()))))
        } ?? label("End of slide show", 16, dim)
        let remaining = _at < _order.count ? max(0, _plan.groups.count - _played) : 0
        let notes = _at < _order.count ? deck.slides[_order[_at]].notes.document.plainText() : ""
        let t = Int(_elapsed)
        let timer = String(printf: "%d:%02d:%02d", Int32(t / 3600), Int32((t / 60) % 60), Int32(t % 60))
        let clock = OfficeDates.format(Date(), "h:mm a")
        func button(_ text: String, _ action: @escaping () -> Void) -> Widget {
            Button(onPressed: action, child: Text(text))
        }
        let counter = _at < _order.count ? "Slide \(_order[_at] + 1) of \(deck.slides.count)" : "End of show"
        let bar = Padding(padding: EdgeInsets(left: 20, top: 10, right: 20, bottom: 10), child: Row(children: [
            label(timer, 26, white),
            SizedBox(width: 12, height: nil, child: nil),
            button(_timerSince == nil ? "Resume" : "Pause") { [weak self] in
                guard let self else { return }
                self.setState {
                    if let since = self._timerSince {
                        self._timerBanked += Date().timeIntervalSince(since)
                        self._timerSince = nil
                    } else {
                        self._timerSince = Date()
                    }
                }
            },
            SizedBox(width: 6, height: nil, child: nil),
            button("Reset") { [weak self] in
                guard let self else { return }
                self.setState {
                    self._timerBanked = 0
                    if self._timerSince != nil { self._timerSince = Date() }
                }
            },
            button("A−") { [weak self] in self?.setState { self?._notesSize = max(12, (self?._notesSize ?? 22) - 2) } },
            SizedBox(width: 4, height: nil, child: nil),
            button("A+") { [weak self] in self?.setState { self?._notesSize = min(48, (self?._notesSize ?? 22) + 2) } },
            SizedBox(width: 12, height: nil, child: nil),
            button(_blank == nil ? "Black" : "Unblack") { [weak self] in
                self?.setState { self?._blank = self?._blank == nil ? Color(0xFF000000) : nil }
            },
            SizedBox(width: 6, height: nil, child: nil),
            button(_seeAll ? "Hide slides" : "See all slides") { [weak self] in self?.setPicker(!(self?._seeAll ?? true)) },
            SizedBox(width: 6, height: nil, child: nil),
            _zoomButton(height: 32),
            SizedBox(width: 12, height: nil, child: nil),
        ] + (_toolsAllowed ? _toolButtons(height: 32) : []) + [
            Expanded(child: Center(child: label(counter, 18, white))),
            label(clock, 22, white),
            SizedBox(width: 16, height: nil, child: nil),
            button("End Show") { [weak self] in self?._end() },
        ]))
        // "See all slides": every slide of the show's order as a thumbnail; a click (or the arrows and Enter) goes there.
        let grid = _slideGrid(thumb: _pickerThumb, label: dim, chosen: white)
        let controls = Padding(padding: EdgeInsets(left: 0, top: 10, right: 0, bottom: 0), child: Row(
            mainAxisAlignment: .center, children: [
                button("◀  Back") { [weak self] in self?._previous() },
                SizedBox(width: 12, height: nil, child: nil),
                button(remaining > 0 ? "Next animation  ▶" : "Next slide  ▶") { [weak self] in self?._next() },
            ]))
        return ColoredBox(color: Color(0xFF1B1B1B), child: Column(crossAxisAlignment: .stretch, children: [
            Expanded(child: Padding(padding: EdgeInsets(left: 20, top: 20, right: 20, bottom: 0), child: Row(
                crossAxisAlignment: .stretch, children: [
                    Expanded(flex: 3, child: Column(crossAxisAlignment: .stretch, children: [
                        label("Current slide", 13, dim),
                        SizedBox(width: nil, height: 6, child: nil),
                        Expanded(child: _seeAll ? grid : show),
                        controls,
                    ])),
                    SizedBox(width: 24, height: nil, child: nil),
                    Expanded(flex: 2, child: Column(crossAxisAlignment: .stretch, children: [
                        label(remaining > 0 ? "Next slide (after \(remaining) more animation\(remaining == 1 ? "" : "s") here)" : "Next slide", 13, dim),
                        SizedBox(width: nil, height: 6, child: nil),
                        next,
                        SizedBox(width: nil, height: 20, child: nil),
                        label("Notes", 13, dim),
                        SizedBox(width: nil, height: 6, child: nil),
                        Expanded(child: SingleChildScrollView(child: Text(
                            notes.isEmpty ? "No notes for this slide." : notes,
                            style: Flutter.TextStyle(color: notes.isEmpty ? dim : white, fontSize: _notesSize, height: 1.35, fontFamily: font)))),
                    ])),
                ]))),
            bar,
        ]))
    }

    // MARK: Pointer

    private func _onDown(_ e: PointerDownEvent) {
        self._focus.requestFocus()
        SoftKeyboard.claimHardwareKeys()
        if e.kind == .touch, !self._sawTouch { self.setState { self._sawTouch = true } }
        if self._askingInk { return }
        let local = self._local(e.position)
        if self._tool.draws, e.buttons & kSecondaryMouseButton == 0, let (p, size) = local {
            if e.kind == .touch {
                // One finger draws; a second one puts the stroke back and raises the controls.
                if self._inkPointer != nil {
                    self._cancelStroke()
                    self._inkPointer = nil
                    self._showControls(fromHold: true)
                    return
                }
                self._inkPointer = e.pointer
            }
            self._inkDown(p, size: size)
            return
        }
        // Zoomed in, a press (one finger) may be a drag that moves the view: it clicks only on coming up where it went down.
        // A second finger landing lets the drag go and raises the controls.
        if self._zoom > 1, !self._zoomPicking, e.buttons & kSecondaryMouseButton == 0, let (p, _) = local {
            if e.kind == .touch, self._panStart != nil { self._panStart = nil; self._showControls(fromHold: true); return }
            self._panStart = (p, self._zoomCenter, false)
            return
        }
        if e.kind == .touch, !self._w.landing {
            // A finger decides on lifting: a tap, a swipe, or a hold that raises the controls. A second finger
            // landing (a two-finger tap) raises them too and is no tap for either finger.
            let second = self._touch.down(e) { [weak self] _ in self?._showControls(fromHold: true) }
            self._touchStart = second ? nil : e.position
            if self._touchStart != nil { self._controlsOpenedByThisTouch = false }
            return
        }
        self._press(at: local?.0 ?? e.position, size: local?.1, secondary: e.buttons & kSecondaryMouseButton != 0)
    }

    private func _onMove(_ e: PointerMoveEvent) {
        if self._drawing, e.kind != .touch || e.pointer == self._inkPointer, let (p, size) = self._local(e.position) {
            self._inkMove(p, size: size)
            return
        }
        if self._panStart != nil, let (p, size) = self._local(e.position) { self._pan(to: p, size: size); return }
        if self._tool == .laser, let (p, size) = self._local(e.position) { self._pointLaser(p, size: size) }
        self._touch.moved(e.pointer, e.position)
    }

    private func _onUp(_ e: PointerUpEvent) {
        if let start = self._panStart {
            self._panStart = nil
            if !start.moved, let (_, size) = self._local(e.position) { self._press(at: start.at, size: size, secondary: false) }
            return
        }
        if self._drawing || (e.kind == .touch && e.pointer == self._inkPointer) {
            self._inkUp()
            if e.pointer == self._inkPointer { self._inkPointer = nil }
            return
        }
        if e.kind == .touch, !self._w.landing {
            self._touch.up(e.pointer)
            guard let start = self._touchStart else { return }
            self._touchStart = nil
            if self._controlsOpenedByThisTouch { self._controlsOpenedByThisTouch = false; return }
            if self._controlsShown { self._hideControls(); return }   // a touch elsewhere puts the controls away
            switch Self.touchStep(from: start, to: e.position) {
            case .tap:
                let local = self._local(e.position)
                self._press(at: local?.0 ?? e.position, size: local?.1, secondary: false)
            case .next: self._next()
            case .previous: self._previous()
            case .none: break
            }
            return
        }
        guard self._w.landing, let start = self._pointerStart else { return }
        self._pointerStart = nil
        let at = self._local(e.position)?.0 ?? e.position
        let dx = at.dx - start.dx, dy = at.dy - start.dy
        if abs(dx) > 40 && abs(dx) > abs(dy) {
            if dx > 0 { self._previous() } else { self._next() }
        } else if abs(dx) < 12 && abs(dy) < 12 { self._next() }
    }

    private func _onHover(_ e: PointerHoverEvent) {
        let local = self._local(e.position)
        if self._tool == .laser, let (p, size) = local { self._pointLaser(p, size: size); return }
        guard !self._w.presenter, !self._tool.draws else { return }
        if let (p, size) = local {
            // A mouse near the bottom raises the bar (with the pens), as a finger's hold does.
            if e.kind == .mouse, self._toolsAllowed, p.dy > size.height - 72 { self._showControls(fromHold: false) }
            self._hover(at: p, size: size)
        } else { self._hideCursorSoon() }
    }

    private func _onCancel(_ e: PointerCancelEvent) {
        if e.pointer == self._inkPointer { self._inkPointer = nil; self._inkUp() }
        self._panStart = nil
        self._pointerStart = nil
        self._touchStart = nil
        self._touch.up(e.pointer)
    }

    // MARK: Build

    override func build(_ context: any BuildContext) -> Widget {
        let deck = _w.deck
        let current: Slide? = _at < _order.count ? deck.slides[_order[_at]] : nil
        let previous: Slide? = _from.flatMap { $0 < _order.count ? deck.slides[_order[$0]] : nil }
        let progress = _controller.value
        var triggered = _triggered
        var elapsed: Double? = nil
        if _playing, let t = _seq {
            let done = triggered[t]?.played ?? 0
            triggered[t, default: .init()].elapsed = _build.value * _plan.length(trigger: t, done)
        } else if _playing {
            elapsed = _build.value * _plan.length(_played)
        }
        var reveals = _plan.reveals(played: _played, elapsed: elapsed, triggered: triggered)
        for id in hiddenClips { reveals.whole[id] = ShapeReveal(effect: .appear, direction: .bottom, progress: 0) }
        let laserKey: Int = _laser.map { Int($0.dx * 8) &* 31 &+ Int($0.dy * 8) } ?? -1
        let inkRevision: Int = _inkRevision &* 65537 &+ laserKey &* 257
        let show = Listener(
            onPointerDown: { [weak self] e in self?._onDown(e) },
            onPointerMove: { [weak self] e in self?._onMove(e) },
            onPointerUp: { [weak self] e in self?._onUp(e) },
            onPointerHover: { [weak self] e in self?._onHover(e) },
            onPointerCancel: { [weak self] e in self?._onCancel(e) },
            behavior: .opaque,
            child: CustomPaint(
                key: _showKey,
                painter: _ShowPainter(current: current, previous: progress < 1 ? previous : nil,
                                      progress: progress, theme: deck.theme, slideSize: deck.slideSize,
                                      cache: _cache, blank: _blank, reveals: reveals, videoFrames: _videoFrames,
                                      letterbox: _w.landing ? (current?.background?.color ?? deck.theme.background) : nil,
                                      assetRevision: _assetRevision,
                                      ink: _at < _order.count ? _ink[_order[_at]] ?? [] : [], laser: _laser,
                                      zoom: _zoom, zoomCenter: _zoomCenter,
                                      revision: inkRevision &+ Int(_zoom * 7) &* 104729 &+ Int(_zoomCenter.dx * 4) &* 613 &+ Int(_zoomCenter.dy * 4) &* 1013 &+ deck.revision &+ Int(progress * 1000) &+ (_blank == nil ? 0 : 7) &+ _at * 10007
                                          &+ _played * 131 &+ _frameSerial &* 977 &+ _videoFrames.keys.reduce(0, &+) &+ Int((elapsed ?? -1) * 1000) * 7919 &+ (_playing ? Int(_build.value * 1000) &* 31 : 0)
                                          &+ _triggered.values.reduce(0) { $0 &+ $1.played } &* 613,
                                      randomKind: _randomKind),
                child: SizedBox(expand: ())))
        let body: Widget = _w.presenter ? _presenterView(context, show: show) : show
        var layers: [Widget] = [body]
        if let r = _highlight, !_w.presenter {
            layers.append(Positioned(left: r.left, top: r.top, width: r.width, height: r.height, child: IgnorePointer(ignoring: true,
                child: DecoratedBox(decoration: BoxDecoration(color: Color(0x40FFFFFF), border: Border.all(color: Color(0xFF808080), width: 2)), child: SizedBox(expand: ())))))
        }
        if _picking, !_w.presenter { layers.append(_pickerOverlay()) }
        if _controlsShown, !_w.presenter, !_picking { layers.append(_touchControls(context)) }
        if _sawTouch, !_w.presenter, !_w.landing, !_picking, !_askingInk, !_w.rehearse { layers.append(_touchHandle(context)) }
        if _w.rehearse { layers.append(_rehearseBar(context)) }
        if _askingInk { layers.append(Positioned(left: 0, top: 0, right: 0, bottom: 0, child: ColoredBox(color: Color(0x80000000), child: _inkQuestion(context)))) }
        // The show covers the editor: the keyboard and a screen reader stay in the show until it ends.
        return KeyboardRegion(name: "Slide Show", modal: true, child: layers.count > 1 ? Stack(alignment: Alignment.topLeft, children: layers) : body)
    }
}

extension SlideTextCache {
    /// A cache with its own text layouts that borrows `images`' decoded
    /// pictures.
    convenience init(images: SlideTextCache) {
        self.init()
        imageSource = images
    }
}

/// The show's drawing, for tests.
enum SlideShowPainting {
    static func revealPath(_ tr: SlideTransition, box: Rect, progress t: Double) -> Path {
        _ShowPainter.revealPath(tr, box: box, progress: t)
    }
}

/// One frame of the show: black, the slide letterboxed, and during a
/// transition the outgoing slide under (or beside) the incoming one.
private final class _ShowPainter: CustomPainter {
    let current: Slide?
    let previous: Slide?
    let progress: Double
    let theme: DeckTheme
    let slideSize: Size
    let cache: SlideTextCache
    let blank: Color?
    let reveals: ShapeReveals
    let videoFrames: [Int: Image]
    let letterbox: Color?
    let assetRevision: Int
    /// The show's ink on the current slide, and the laser's spot, both in slide points.
    let ink: [ShowInkStroke]
    let laser: Offset?
    /// The zoom (1: the whole slide) and the slide point in the middle of the view.
    let zoom: Double
    let zoomCenter: Offset
    let revision: Int
    /// Random: the kind this playing of it drew.
    let randomKind: SlideTransition.Kind

    init(current: Slide?, previous: Slide?, progress: Double, theme: DeckTheme, slideSize: Size,
         cache: SlideTextCache, blank: Color?, reveals: ShapeReveals, videoFrames: [Int: Image] = [:], letterbox: Color? = nil, assetRevision: Int = 0,
         ink: [ShowInkStroke] = [], laser: Offset? = nil, zoom: Double = 1, zoomCenter: Offset = Offset(0, 0), revision: Int,
         randomKind: SlideTransition.Kind = .fade) {
        self.randomKind = randomKind
        self.zoom = zoom
        self.zoomCenter = zoomCenter
        self.ink = ink
        self.laser = laser
        self.current = current
        self.previous = previous
        self.progress = progress
        self.theme = theme
        self.slideSize = slideSize
        self.cache = cache
        self.blank = blank
        self.reveals = reveals
        self.videoFrames = videoFrames
        self.letterbox = letterbox
        self.assetRevision = assetRevision
        self.revision = revision
        super.init()
    }

    override func paint(_ canvas: any Canvas, _ size: Size) {
        let black = Paint()
        black.style = .fill
        black.color = blank ?? letterbox ?? Color(0xFF000000)
        canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), black)
        if blank != nil { return }
        let scale = min(size.width / slideSize.width, size.height / slideSize.height)
        let w = (slideSize.width * scale).rounded(), h = (slideSize.height * scale).rounded()
        let box = Rect.fromLTWH(((size.width - w) / 2).rounded(), ((size.height - h) / 2).rounded(), w, h)
        guard let current else {
            let tp = TextPainter(text: TextSpan(text: "End of slide show, click to exit.", style: Flutter.TextStyle(
                color: Color(0xFFBBBBBB), fontSize: 18, fontFamily: OfficeFonts.sans)), textDirection: .ltr)
            tp.layout(minWidth: 0, maxWidth: size.width)
            tp.paint(canvas, Offset(24, 24))
            tp.dispose()
            return
        }
        func draw(_ slide: Slide, at offset: Offset) {
            canvas.save()
            canvas.translate(box.left + offset.dx, box.top + offset.dy)
            // The outgoing slide as its animations left it: all played.
            SlidePainter(slide: slide, theme: theme, slideSize: slideSize, revision: 0, cache: cache,
                         reveals: slide === current ? reveals : ShapeReveals(), placeholders: false)
                .paint(canvas, Size(w, h))
            if slide === current {
                // The playing clip's frame over its poster, fitted to the frame.
                let k = w / slideSize.width
                for shape in slide.shapes where shape.media != nil {
                    guard let img = videoFrames[shape.id] else { continue }
                    let f = shape.frame
                    let iw = Double(img.width), ih = Double(img.height)
                    let fit = min(f.width / iw, f.height / ih)
                    let dw = iw * fit, dh = ih * fit
                    let dst = Rect.fromLTWH((f.left + (f.width - dw) / 2) * k, (f.top + (f.height - dh) / 2) * k, dw * k, dh * k)
                    canvas.drawImageRect(img, Rect.fromLTWH(0, 0, iw, ih), dst, Paint())
                }
                // The presenter's ink, then the laser's spot: a red dot in a soft glow.
                for stroke in ink { stroke.paint(canvas, scale: k) }
                if let laser {
                    let c = Offset(laser.dx * k, laser.dy * k), r = max(4, 6 * k)
                    let glow = Paint()
                    glow.style = .fill
                    glow.color = Color(0x55FF0000)
                    canvas.drawCircle(c, r * 2, glow)
                    let dot = Paint()
                    dot.style = .fill
                    dot.color = Color(0xFFFF1A1A)
                    canvas.drawCircle(c, r, dot)
                }
            }
            canvas.restore()
        }
        canvas.save()
        canvas.clipRect(box)
        if zoom > 1 {
            // Zoomed: the slide point zoomCenter at the middle of the box, everything `zoom` times larger.
            canvas.translate(box.left + w / 2, box.top + h / 2)
            canvas.scale(zoom, zoom)
            canvas.translate(-(box.left + zoomCenter.dx * scale), -(box.top + zoomCenter.dy * scale))
        }
        guard let previous, progress < 1 else {
            draw(current, at: .zero)
            canvas.restore()
            return
        }
        let t = progress
        var kind = current.transition.raw != nil ? .fade : current.transition.kind
        if kind == .random { kind = randomKind }
        // PresentationML's dir names where the motion heads: "l" moves the
        // picture leftwards, so the new slide enters from the right.
        let (dx, dy): (Double, Double) = {
            switch current.transition.direction {
            case .left: return (w, 0)
            case .right: return (-w, 0)
            case .up: return (0, h)
            case .down: return (0, -h)
            }
        }()
        switch kind {
        case .push:
            draw(previous, at: Offset(-dx * t, -dy * t))
            draw(current, at: Offset(dx * (1 - t), dy * (1 - t)))
        case .cover:
            draw(previous, at: .zero)
            draw(current, at: Offset(dx * (1 - t), dy * (1 - t)))
        case .pull:
            draw(current, at: .zero)
            draw(previous, at: Offset(-dx * t, -dy * t))
        case .split:
            // The new slide opens from the middle (out) or closes in from both edges (in), in two halves.
            let tr = current.transition
            draw(previous, at: .zero)
            let bars: [Rect]
            let cx = box.left + w / 2, cy = box.top + h / 2
            if tr.vertical {
                let half = h / 2 * t
                bars = tr.inward
                    ? [Rect.fromLTRB(box.left, box.top, box.right, box.top + half), Rect.fromLTRB(box.left, box.bottom - half, box.right, box.bottom)]
                    : [Rect.fromLTRB(box.left, cy - half, box.right, cy + half)]
            } else {
                let half = w / 2 * t
                bars = tr.inward
                    ? [Rect.fromLTRB(box.left, box.top, box.left + half, box.bottom), Rect.fromLTRB(box.right - half, box.top, box.right, box.bottom)]
                    : [Rect.fromLTRB(cx - half, box.top, cx + half, box.bottom)]
            }
            for bar in bars {
                canvas.save()
                canvas.clipRect(bar)
                draw(current, at: .zero)
                canvas.restore()
            }
        case .zoom:
            // In: the new slide grows from the middle over the old one. Out: the old one shrinks away.
            let growing = current.transition.zoomIn
            draw(growing ? previous : current, at: .zero)
            let scale = growing ? t : 1 - t
            canvas.save()
            canvas.translate(box.left + w / 2, box.top + h / 2)
            canvas.scale(scale, scale)
            canvas.translate(-(box.left + w / 2), -(box.top + h / 2))
            draw(growing ? current : previous, at: .zero)
            canvas.restore()
        case .wipe:
            draw(previous, at: .zero)
            let reveal: Rect
            switch current.transition.direction {
            case .left: reveal = Rect.fromLTRB(box.right - w * t, box.top, box.right, box.bottom)
            case .right: reveal = Rect.fromLTRB(box.left, box.top, box.left + w * t, box.bottom)
            case .up: reveal = Rect.fromLTRB(box.left, box.bottom - h * t, box.right, box.bottom)
            case .down: reveal = Rect.fromLTRB(box.left, box.top, box.right, box.top + h * t)
            }
            canvas.save()
            canvas.clipRect(reveal)
            draw(current, at: .zero)
            canvas.restore()
        case .fade where current.transition.throughBlack:
            // Out to black over the first half, in from black over the second.
            let fade = Paint()
            fade.color = Color(Int(((t < 0.5 ? 1 - 2 * t : 2 * t - 1) * 255).rounded()) << 24)
            canvas.saveLayer(box, fade)
            draw(t < 0.5 ? previous : current, at: .zero)
            canvas.restore()
        case .cut:
            // At once; through black, a moment of black first.
            if !current.transition.throughBlack || t >= 0.5 { draw(current, at: .zero) }
        case .dissolve, .randomBars, .blinds, .checkerboard, .comb, .strips, .shape, .wheel, .wedge:
            draw(previous, at: .zero)
            if kind == .comb {
                // Teeth of the new slide sliding in from both sides, alternately.
                let tr = current.transition, n = 8
                for i in 0..<n {
                    let sign: Double = i % 2 == 0 ? 1 : -1
                    let band = tr.vertical
                        ? Rect.fromLTWH(box.left + w * Double(i) / Double(n), box.top, w / Double(n), h)
                        : Rect.fromLTWH(box.left, box.top + h * Double(i) / Double(n), w, h / Double(n))
                    canvas.save()
                    canvas.clipRect(band)
                    draw(current, at: tr.vertical ? Offset(0, sign * h * (1 - t)) : Offset(sign * w * (1 - t), 0))
                    canvas.restore()
                }
            } else {
                canvas.save()
                canvas.clipPath(Self.revealPath(current.transition, box: box, progress: t))
                draw(current, at: .zero)
                canvas.restore()
            }
        case .newsflash:
            // The new slide spins in from the middle, growing.
            draw(previous, at: .zero)
            canvas.save()
            canvas.translate(box.left + w / 2, box.top + h / 2)
            canvas.rotate((1 - t) * 4 * .pi)
            canvas.scale(max(t, 0.001), max(t, 0.001))
            canvas.translate(-(box.left + w / 2), -(box.top + h / 2))
            draw(current, at: .zero)
            canvas.restore()
        default:
            draw(previous, at: .zero)
            let fade = Paint()
            fade.color = Color(Int((t * 255).rounded()) << 24)
            canvas.saveLayer(box, fade)
            draw(current, at: .zero)
            canvas.restore()
        }
        canvas.restore()
    }

    /// Where the new slide shows `progress` of the way through a transition that reveals it in place
    /// (dissolve, bars, blinds, checkerboard, strips, shape, wheel), in the view's points.
    static func revealPath(_ tr: SlideTransition, box: Rect, progress t: Double) -> Path {
        let path = Path()
        let w = box.width, h = box.height, cx = box.left + w / 2, cy = box.top + h / 2
        func rect(_ r: Rect) {
            path.addPolygon([Offset(r.left, r.top), Offset(r.right, r.top), Offset(r.right, r.bottom), Offset(r.left, r.bottom)], true)
        }
        // A fixed scatter, the same every run: when each cell or bar of a dissolve comes in.
        func order(_ i: Int) -> Double {
            var x = UInt32(truncatingIfNeeded: i) &* 2654435761 &+ 0x9E3779B9  // in UInt32: the same bits as Int64 math, and wasm32 Int cannot hold the literals
            x ^= x >> 15; x = x &* 2246822519; x ^= x >> 13
            return Double(x % 10000) / 10000
        }
        switch tr.kind {
        case .dissolve:
            let cols = 48, rows = max(1, Int((Double(cols) * h / max(w, 1)).rounded()))
            for r in 0..<rows { for c in 0..<cols where order(r * cols + c) < t {
                rect(Rect.fromLTWH(box.left + w * Double(c) / Double(cols), box.top + h * Double(r) / Double(rows),
                                   w / Double(cols) + 0.5, h / Double(rows) + 0.5))
            } }
        case .randomBars:
            let n = 120
            for i in 0..<n where order(i) < t {
                rect(tr.vertical ? Rect.fromLTWH(box.left + w * Double(i) / Double(n), box.top, w / Double(n) + 0.5, h)
                                 : Rect.fromLTWH(box.left, box.top + h * Double(i) / Double(n), w, h / Double(n) + 0.5))
            }
        case .blinds:
            let n = 6
            for i in 0..<n {
                rect(tr.vertical ? Rect.fromLTWH(box.left + w * Double(i) / Double(n), box.top, w / Double(n) * t, h)
                                 : Rect.fromLTWH(box.left, box.top + h * Double(i) / Double(n), w, h / Double(n) * t))
            }
        case .checkerboard:
            // Squares across (or down), every other one a half-square behind, each wiping in its direction.
            let side = (tr.vertical ? w : h) / 8
            let across = Int(((tr.vertical ? h : w) / side).rounded(.up)) + 1
            for row in 0..<8 {
                for col in 0..<across {
                    let lag = row % 2 == 0 ? 0 : side / 2
                    let start = Double(col) * side - lag
                    let shown = max(0, min(side, (Double(across) * side) * t - Double(col) * side))
                    guard shown > 0 else { continue }
                    rect(tr.vertical ? Rect.fromLTWH(box.left + Double(row) * side, box.top + start, side, shown)
                                     : Rect.fromLTWH(box.left + start, box.top + Double(row) * side, shown, side))
                }
            }
        case .strips:
            // A diagonal edge from the corner opposite the one the stripes head to.
            let reach = (w + h) * t
            let fromRight = tr.corner == .leftUp || tr.corner == .leftDown
            let fromBottom = tr.corner == .leftUp || tr.corner == .rightUp
            let x0 = fromRight ? box.right : box.left, y0 = fromBottom ? box.bottom : box.top
            let sx: Double = fromRight ? -1 : 1, sy: Double = fromBottom ? -1 : 1
            path.addPolygon([Offset(x0, y0), Offset(x0 + sx * reach, y0), Offset(x0, y0 + sy * reach)], true)
        case .shape:
            switch tr.outline {
            case .circle:
                let r = t * (w * w + h * h).squareRoot() / 2
                path.addOval(Rect.fromLTRB(cx - r, cy - r, cx + r, cy + r))
            case .diamond:
                path.addPolygon([Offset(cx, cy - h * t), Offset(cx + w * t, cy), Offset(cx, cy + h * t), Offset(cx - w * t, cy)], true)
            case .plus:
                rect(Rect.fromLTRB(box.left, cy - h / 2 * t, box.right, cy + h / 2 * t))
                rect(Rect.fromLTRB(cx - w / 2 * t, box.top, cx + w / 2 * t, box.bottom))
            }
        case .wheel:
            // Each spoke sweeps clockwise from twelve o'clock, all together.
            let n = max(1, tr.spokes), r = (w * w + h * h).squareRoot()
            for k in 0..<n {
                let a0 = -Double.pi / 2 + 2 * .pi * Double(k) / Double(n), sweep = 2 * .pi / Double(n) * t
                var points = [Offset(cx, cy)]
                for j in 0...24 {
                    let a = a0 + sweep * Double(j) / 24
                    points.append(Offset(cx + r * cos(a), cy + r * sin(a)))
                }
                path.addPolygon(points, true)
            }
        case .wedge:
            // Two edges sweeping from twelve o'clock down both sides, meeting at six.
            let r = (w * w + h * h).squareRoot()
            var points = [Offset(cx, cy)]
            for j in 0...48 {
                let a = -Double.pi / 2 - .pi * t + 2 * .pi * t * Double(j) / 48
                points.append(Offset(cx + r * cos(a), cy + r * sin(a)))
            }
            path.addPolygon(points, true)
        default:
            rect(box)
        }
        return path
    }

    override func shouldRepaint(_ oldDelegate: CustomPainter) -> Bool {
        guard let old = oldDelegate as? _ShowPainter else { return true }
        return old.assetRevision != assetRevision || old.revision != revision || old.current !== current || old.previous !== previous
    }
}
