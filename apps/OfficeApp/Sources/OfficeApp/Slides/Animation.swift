// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Animations (docs/plans/slides.md, S7; S-AN-1): PowerPoint's everyday
// entrances (Appear, Fade, Fly In, Wipe, Zoom), emphasis effects (Pulse,
// Spin, Grow/Shrink, Teeter, Transparency), exits and motion paths, each
// started on a click, with the previous one, or after it, or by a click on
// another shape (a trigger). A slide's list is read from
// its `p:timing` when that holds nothing else, written back as read while
// unchanged, and otherwise written as PowerPoint's own timing tree. The
// show plays it a click at a time (`AnimationPlan`).

import Flutter
import OfficeText
import FlutterSwiftBridge
import Foundation

struct ShapeAnimation: Equatable {
    /// The gallery's four sections, and PowerPoint's `presetClass` for each.
    enum Kind: String, CaseIterable {
        case entrance, emphasis, exit, path

        var name: String {
            switch self {
            case .entrance: return "Entrance"
            case .emphasis: return "Emphasis"
            case .exit: return "Exit"
            case .path: return "Motion Paths"
            }
        }

        var presetClass: String {
            switch self {
            case .entrance: return "entr"
            case .emphasis: return "emph"
            case .exit: return "exit"
            case .path: return "path"
            }
        }
    }

    enum Effect: String, CaseIterable {
        case appear, fade, flyIn, wipe, zoom
        case pulse, spin, growShrink, teeter, transparency
        case disappear, fadeOut, flyOut, wipeOut, zoomOut
        case lines, circle, customPath

        var kind: Kind {
            switch self {
            case .appear, .fade, .flyIn, .wipe, .zoom: return .entrance
            case .pulse, .spin, .growShrink, .teeter, .transparency: return .emphasis
            case .disappear, .fadeOut, .flyOut, .wipeOut, .zoomOut: return .exit
            case .lines, .circle, .customPath: return .path
            }
        }

        var name: String {
            switch self {
            case .appear: return "Appear"
            case .fade, .fadeOut: return "Fade"
            case .flyIn: return "Fly In"
            case .wipe, .wipeOut: return "Wipe"
            case .zoom, .zoomOut: return "Zoom"
            case .pulse: return "Pulse"
            case .spin: return "Spin"
            case .growShrink: return "Grow/Shrink"
            case .teeter: return "Teeter"
            case .transparency: return "Transparency"
            case .disappear: return "Disappear"
            case .flyOut: return "Fly Out"
            case .lines: return "Lines"
            case .circle: return "Shapes"
            case .customPath: return "Custom Path"
            }
        }

        /// The gallery's effects of `kind`, in order (a custom path is only ever read from a file).
        static func gallery(_ kind: Kind) -> [Effect] { allCases.filter { $0.kind == kind && $0 != .customPath } }

        /// PowerPoint's preset number for the effect (a line's depends on its direction).
        func presetID(_ d: Direction) -> Int {
            switch self {
            case .appear, .disappear: return 1
            case .flyIn, .flyOut: return 2
            case .fade, .fadeOut: return 10
            case .wipe, .wipeOut: return 22
            case .zoom, .zoomOut: return 53
            case .pulse: return 26
            case .spin: return 8
            case .growShrink: return 6
            case .teeter: return 32
            case .transparency: return 9
            case .lines:
                switch d {
                case .bottom: return 42
                case .left: return 35
                case .right: return 63
                case .top: return 64
                }
            case .circle: return 1
            case .customPath: return 0
            }
        }

        /// The effect a file's `presetClass` and `presetID` name, or nil for one this app does not model.
        /// A motion path of any other preset is a custom path: it moves the same, it just is not named.
        static func read(class cls: String, preset: Int) -> Effect? {
            if cls == "path" {
                switch preset {
                case 42, 35, 63, 64: return .lines
                case 1: return .circle
                default: return .customPath
                }
            }
            guard let kind = Kind.allCases.first(where: { $0.presetClass == cls }) else { return nil }
            return allCases.first { $0.kind == kind && $0 != .lines && $0.presetID(.bottom) == preset }
        }

        var hasDirection: Bool { [.flyIn, .wipe, .flyOut, .wipeOut, .lines].contains(self) }

        /// The Effect Options name of a direction: where an entrance comes from, where an exit goes, which way a line runs.
        func directionName(_ d: Direction) -> String {
            let word = d.rawValue.prefix(1).uppercased() + d.rawValue.dropFirst()
            switch kind {
            case .exit: return "To " + word
            case .path: return d == .bottom ? "Down" : d == .top ? "Up" : word
            default: return "From " + word
            }
        }

        var defaultDuration: Double {
            switch self {
            case .appear, .disappear, .transparency: return 0
            case .spin, .growShrink, .lines, .circle, .customPath: return 2
            case .teeter: return 1
            default: return 0.5
            }
        }

        /// Grow/Shrink's scale, Spin's degrees (negative: counterclockwise), Transparency's opacity left.
        var defaultAmount: Double {
            switch self {
            case .growShrink: return 1.5
            case .spin: return 360
            case .transparency: return 0.5
            default: return 0
            }
        }

        /// How an exit is drawn: its entrance run backwards.
        var entranceLook: Effect {
            switch self {
            case .disappear: return .appear
            case .fadeOut: return .fade
            case .flyOut: return .flyIn
            case .wipeOut: return .wipe
            case .zoomOut: return .zoom
            default: return self
            }
        }

        /// A new path effect's route, in fractions of the slide from where the shape is.
        func defaultPath(_ d: Direction) -> String? {
            switch self {
            case .lines:
                switch d {
                case .bottom: return "M 0 0 L 0 0.25 E"
                case .top: return "M 0 0 L 0 -0.25 E"
                case .left: return "M 0 0 L -0.25 0 E"
                case .right: return "M 0 0 L 0.25 0 E"
                }
            case .circle:
                // A circle a quarter of the slide wide (round on a 16:9 slide), starting and ending where the shape is.
                let rx = 0.125, ry = 0.2222, k = 0.5523
                func f(_ v: Double) -> String { animationNumber(v) }
                return "M 0 0 C 0 \(f(-k * ry)) \(f(rx - k * rx)) \(f(-ry)) \(f(rx)) \(f(-ry)) "
                    + "C \(f(rx + k * rx)) \(f(-ry)) \(f(2 * rx)) \(f(-k * ry)) \(f(2 * rx)) 0 "
                    + "C \(f(2 * rx)) \(f(k * ry)) \(f(rx + k * rx)) \(f(ry)) \(f(rx)) \(f(ry)) "
                    + "C \(f(rx - k * rx)) \(f(ry)) 0 \(f(k * ry)) 0 0 Z"
            default: return nil
            }
        }
    }

    enum Start: String, CaseIterable {
        case onClick, withPrevious, afterPrevious

        var name: String {
            switch self {
            case .onClick: return "On Click"
            case .withPrevious: return "With Previous"
            case .afterPrevious: return "After Previous"
            }
        }

        var nodeType: String {
            switch self {
            case .onClick: return "clickEffect"
            case .withPrevious: return "withEffect"
            case .afterPrevious: return "afterEffect"
            }
        }
    }

    /// Where the shape comes in from or goes to (Fly, Wipe), or which way a line runs.
    enum Direction: String, CaseIterable {
        case bottom, left, right, top

        var name: String { "From " + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

        /// PowerPoint's presetSubtype for the direction.
        var subtype: Int {
            switch self {
            case .top: return 1
            case .right: return 2
            case .bottom: return 4
            case .left: return 8
            }
        }

        init?(subtype: Int) {
            switch subtype {
            case 1: self = .top
            case 2: self = .right
            case 4: self = .bottom
            case 8: self = .left
            default: return nil
            }
        }

        init?(linePreset: Int) {
            switch linePreset {
            case 42: self = .bottom
            case 35: self = .left
            case 63: self = .right
            case 64: self = .top
            default: return nil
            }
        }
    }

    /// The deck's id of the shape that is animated.
    var shapeId: Int
    /// One paragraph of its text (a build "by paragraph"), or nil for the
    /// whole shape.
    var paragraph: Int? = nil
    var effect: Effect
    var start: Start = .onClick
    var direction: Direction = .bottom
    /// Seconds.
    var duration: Double
    var delay: Double = 0
    /// Grow/Shrink's scale, Spin's degrees, Transparency's opacity (`Effect.defaultAmount`).
    var amount: Double = 0
    /// A motion path's route: PowerPoint's path text (`M x y L x y C … E`), in fractions of the slide.
    var path: String? = nil
    /// The deck's id of the shape whose click starts this animation (Trigger > On Click of); nil: the slide's clicks.
    var trigger: Int? = nil

    init(shapeId: Int, paragraph: Int? = nil, effect: Effect, start: Start = .onClick,
         direction: Direction = .bottom, duration: Double? = nil, delay: Double = 0,
         amount: Double? = nil, path: String? = nil, trigger: Int? = nil) {
        self.shapeId = shapeId
        self.paragraph = paragraph
        self.effect = effect
        self.start = start
        self.direction = direction
        self.duration = duration ?? effect.defaultDuration
        self.delay = delay
        self.amount = amount ?? effect.defaultAmount
        self.path = path ?? effect.defaultPath(direction)
        self.trigger = trigger
    }

    /// Another effect from the gallery, keeping the start, timing and trigger: the duration and amount reset where
    /// they mean something else now, and a preset path follows the effect.
    mutating func setEffect(_ e: Effect) {
        let was = effect
        guard e != was else { return }
        effect = e
        if was.kind != e.kind || was.defaultDuration == 0 || e.defaultDuration == 0 { duration = e.defaultDuration }
        amount = e.defaultAmount
        path = e.defaultPath(direction)
    }

    /// Effect Options' direction; a line turns with it.
    mutating func setDirection(_ d: Direction) {
        direction = d
        if effect == .lines { path = effect.defaultPath(d) }
    }
}

// MARK: - Playing

/// A slide's animations as the show plays them: groups, one per click
/// (the first may start by itself), each animation at an offset in its
/// group; and each trigger shape's own groups, one per click on it.
struct AnimationPlan: Equatable {
    struct Step: Equatable {
        var animation: ShapeAnimation
        /// Seconds from the group's start.
        var begin: Double
        var end: Double { begin + animation.delay + animation.duration }
    }

    /// How far a trigger's sequence has played: `played` groups done, group `played` `elapsed` seconds in.
    struct Progress: Equatable {
        var played = 0
        var elapsed: Double? = nil
    }

    var groups: [[Step]] = []
    /// The first group starts with the slide, without a click.
    var autoStart = false
    /// The groups each trigger shape's clicks play, by the deck id of that shape.
    var triggers: [Int: [[Step]]] = [:]
    /// The trigger shapes in the order their animations are listed.
    var triggerOrder: [Int] = []

    init(_ animations: [ShapeAnimation]) {
        (groups, autoStart) = Self.group(animations.filter { $0.trigger == nil })
        for a in animations {
            guard let t = a.trigger, !triggerOrder.contains(t) else { continue }
            triggerOrder.append(t)
            triggers[t] = Self.group(animations.filter { $0.trigger == t }).groups
        }
    }

    private static func group(_ animations: [ShapeAnimation]) -> (groups: [[Step]], autoStart: Bool) {
        var groups: [[Step]] = []
        var autoStart = false
        var groupStart: [Step] = []
        var subgroupBegin = 0.0
        var previousEnd = 0.0
        for (i, a) in animations.enumerated() {
            switch a.start {
            case .onClick:
                if !groupStart.isEmpty { groups.append(groupStart) }
                groupStart = []
                subgroupBegin = 0
                previousEnd = 0
            case .withPrevious:
                if i == 0 { autoStart = true }
            case .afterPrevious:
                if i == 0 { autoStart = true }
                subgroupBegin = previousEnd
            }
            let step = Step(animation: a, begin: subgroupBegin)
            groupStart.append(step)
            previousEnd = max(previousEnd, step.end)
        }
        if !groupStart.isEmpty { groups.append(groupStart) }
        return (groups, autoStart)
    }

    func length(_ group: Int) -> Double { Self.length(groups[group]) }

    func length(trigger: Int, _ group: Int) -> Double { Self.length(triggers[trigger]?[group] ?? []) }

    private static func length(_ steps: [Step]) -> Double { steps.map(\.end).max() ?? 0 }

    /// How every animated shape (or paragraph) is drawn with `played` main
    /// groups done and group `played` `elapsed` seconds in (nil: not
    /// started), and each trigger's sequence as far as `triggered` says.
    /// A shape whose first animation is an entrance is hidden until it
    /// starts; each started animation then changes it in list order.
    /// Shapes drawn as they are have no entry.
    func reveals(played: Int, elapsed: Double?, triggered: [Int: Progress] = [:]) -> ShapeReveals {
        // Every step with how far it is through: nil not started.
        var steps: [(ShapeAnimation, Double?)] = []
        func add(_ groups: [[Step]], _ played: Int, _ elapsed: Double?) {
            for (g, group) in groups.enumerated() {
                for step in group {
                    let a = step.animation
                    var p: Double? = g < played ? 1 : nil
                    if g == played, let t = elapsed {
                        let start = step.begin + a.delay
                        if t >= start {
                            p = a.duration <= 0 ? 1 : min(1, (t - start) / a.duration)
                            if a.duration > 0, t == start { p = nil }
                        }
                    }
                    steps.append((a, p))
                }
            }
        }
        add(groups, played, elapsed)
        for t in triggerOrder {
            let state = triggered[t] ?? Progress()
            add(triggers[t] ?? [], state.played, state.elapsed)
        }
        struct Key: Hashable { var shape: Int; var paragraph: Int? }
        var looks: [Key: ShapeReveal] = [:]
        var order: [Key] = []
        for (a, _) in steps {
            let k = Key(shape: a.shapeId, paragraph: a.paragraph)
            guard looks[k] == nil else { continue }
            order.append(k)
            var r = ShapeReveal(effect: .appear, direction: .bottom, progress: 1)
            if a.effect.kind == .entrance { r = ShapeReveal(effect: a.effect, direction: a.direction, progress: 0) }
            looks[k] = r
        }
        for (a, p) in steps {
            guard let p else { continue }
            let k = Key(shape: a.shapeId, paragraph: a.paragraph)
            looks[k]?.apply(a, p)
        }
        var out = ShapeReveals()
        for k in order {
            guard let r = looks[k], !r.isPlain else { continue }
            if let para = k.paragraph { out.paragraphs[k.shape, default: [:]][para] = r } else { out.whole[k.shape] = r }
        }
        return out
    }

    /// The click number each animation shows in the editor ("1", "2"…;
    /// 0 for one that starts with the slide). A triggered animation counts
    /// clicks on its trigger shape.
    static func clickNumbers(_ animations: [ShapeAnimation]) -> [Int] {
        var n: [Int?: Int] = [:]
        var out: [Int] = []
        for a in animations {
            if a.start == .onClick || (a.trigger != nil && n[a.trigger] == nil) { n[a.trigger, default: 0] += 1 }
            out.append(n[a.trigger] ?? 0)
        }
        return out
    }
}

/// How a shape is drawn mid-show: moved along a path (`dx`, `dy`, in
/// fractions of the slide), turned, scaled and faded by emphasis effects,
/// and `progress` into an entrance (hidden at 0, whole at 1; an exit is
/// its entrance run backwards).
struct ShapeReveal: Equatable {
    var effect: ShapeAnimation.Effect
    var direction: ShapeAnimation.Direction
    var progress: Double
    var dx = 0.0, dy = 0.0
    /// Degrees clockwise.
    var rotation = 0.0
    var scale = 1.0
    var opacity = 1.0

    var isPlain: Bool { progress >= 1 && dx == 0 && dy == 0 && rotation == 0 && scale == 1 && opacity >= 1 }

    /// The look after `a` has run `p` of the way (0 < p ≤ 1).
    mutating func apply(_ a: ShapeAnimation, _ p: Double) {
        switch a.effect.kind {
        case .entrance:
            effect = a.effect
            direction = a.direction
            progress = p
        case .exit:
            effect = a.effect.entranceLook
            direction = a.direction
            progress = 1 - p
        case .emphasis:
            switch a.effect {
            case .growShrink: scale *= 1 + (a.amount - 1) * p
            case .spin: rotation += a.amount * p
            case .transparency: opacity = a.amount
            case .pulse: scale *= 1 + 0.05 * sin(Double.pi * p)
            case .teeter: rotation += 2 * sin(4 * Double.pi * p)
            default: break
            }
        case .path:
            // Half the time speeding up, half slowing down (accel and decel 50%).
            let e = p < 0.5 ? 2 * p * p : 1 - 2 * (1 - p) * (1 - p)
            let (x, y) = MotionPath(a.path ?? "").point(at: e)
            dx += x
            dy += y
        }
    }
}

/// A motion path's route (PowerPoint's `M`, `L`, `C`, `Z`, `E` path text, in fractions of the slide), walked at an even speed.
struct MotionPath {
    /// The route as short straight pieces.
    private(set) var points: [(Double, Double)] = []

    init(_ text: String) {
        var nums: [Double] = []
        var command: Character = "M"
        var start = (0.0, 0.0)
        var cur = (0.0, 0.0)
        func flush() {
            switch command {
            case "M":
                guard nums.count >= 2 else { return }
                cur = (nums[0], nums[1]); start = cur
                points.append(cur)
                nums.removeFirst(2)
                command = "L"
                flush()
            case "L":
                while nums.count >= 2 {
                    cur = (nums[0], nums[1]); points.append(cur)
                    nums.removeFirst(2)
                }
            case "C":
                while nums.count >= 6 {
                    let p0 = cur, p1 = (nums[0], nums[1]), p2 = (nums[2], nums[3]), p3 = (nums[4], nums[5])
                    for i in 1...16 {
                        let t = Double(i) / 16, u = 1 - t
                        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                        points.append((a * p0.0 + b * p1.0 + c * p2.0 + d * p3.0, a * p0.1 + b * p1.1 + c * p2.1 + d * p3.1))
                    }
                    cur = p3
                    nums.removeFirst(6)
                }
            default: break
            }
        }
        var token = ""
        func endToken() {
            if !token.isEmpty, let v = Double(token) { nums.append(v) }
            token = ""
        }
        for ch in text {
            if ch.isLetter && ch != "e" {
                endToken(); flush()
                nums = []
                command = Character(ch.uppercased())
                if command == "Z" { cur = start; points.append(cur) }
            } else if ch == " " || ch == "," {
                endToken()
            } else {
                token.append(ch)
            }
        }
        endToken(); flush()
    }

    /// Where the route is `f` of the way along it, by length.
    func point(at f: Double) -> (Double, Double) {
        guard let first = points.first else { return (0, 0) }
        var lengths: [Double] = [0]
        for i in 1..<max(1, points.count) {
            let a = points[i - 1], b = points[i]
            lengths.append(lengths[i - 1] + ((b.0 - a.0) * (b.0 - a.0) + (b.1 - a.1) * (b.1 - a.1)).squareRoot())
        }
        let total = lengths.last ?? 0
        guard total > 0 else { return first }
        let want = min(1, max(0, f)) * total
        for i in 1..<points.count where lengths[i] >= want {
            let span = lengths[i] - lengths[i - 1]
            let t = span > 0 ? (want - lengths[i - 1]) / span : 1
            let a = points[i - 1], b = points[i]
            return (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)
        }
        return points[points.count - 1]
    }
}

/// The reveals for a slide: whole shapes, and paragraphs of text shapes.
/// Anything absent is drawn as it is.
struct ShapeReveals {
    var whole: [Int: ShapeReveal] = [:]
    var paragraphs: [Int: [Int: ShapeReveal]] = [:]

    var isEmpty: Bool { whole.isEmpty && paragraphs.isEmpty }
}

// MARK: - File

enum AnimationXML {
    /// The effects in a `p:timing`, by the file's shape ids (a triggered
    /// one's `trigger` is the file id of its trigger shape too) — or nil
    /// when it holds anything this app does not model (other presets,
    /// repeats, text by word or letter, media, …), in which case the slide
    /// keeps it as read.
    static func read(_ timing: XNode) -> [(spid: Int, animation: ShapeAnimation)]? {
        guard let root = timing.first("p:tnLst")?.first("p:par")?.first("p:cTn"),
              root["nodeType"] == "tmRoot" else { return nil }
        // PowerPoint writes an empty root on a slide with no animations.
        let seqs = root.first("p:childTnLst")?.children ?? []
        if seqs.isEmpty { return [] }
        var out: [(Int, ShapeAnimation)] = []
        var mains = 0
        for seq in seqs {
            guard seq.name == "p:seq", let ctn = seq.first("p:cTn") else { return nil }
            var trigger: Int? = nil
            switch ctn["nodeType"] {
            case "mainSeq":
                mains += 1
                guard mains == 1 else { return nil }
            case "interactiveSeq":
                // Started by a click on one whole shape.
                guard let conds = ctn.first("p:stCondLst")?.all("p:cond"), conds.count == 1, conds[0]["evt"] == "onClick",
                      let t = conds[0].first("p:tgtEl")?.first("p:spTgt"), t.children.isEmpty,
                      let spid = t["spid"].flatMap(Int.init) else { return nil }
                trigger = spid
            default: return nil
            }
            guard let read = _sequence(ctn, trigger: trigger) else { return nil }
            out += read
        }
        return out
    }

    private static func _sequence(_ seq: XNode, trigger: Int?) -> [(Int, ShapeAnimation)]? {
        var out: [(Int, ShapeAnimation)] = []
        for click in seq.first("p:childTnLst")?.all("p:par") ?? [] {
            for sub in click.first("p:cTn")?.first("p:childTnLst")?.all("p:par") ?? [] {
                for effect in sub.first("p:cTn")?.first("p:childTnLst")?.all("p:par") ?? [] {
                    guard let ctn = effect.first("p:cTn"), let cls = ctn["presetClass"],
                          let preset = ctn["presetID"].flatMap(Int.init),
                          let kind = ShapeAnimation.Effect.read(class: cls, preset: preset),
                          let node = ctn["nodeType"],
                          let start = ShapeAnimation.Start.allCases.first(where: { $0.nodeType == node }),
                          ctn["repeatCount"] == nil, ctn["autoRev"] == nil, ctn["spd"] == nil,
                          _all(ctn, "p:iterate").isEmpty else { return nil }
                    // Every behaviour aims at one shape, or one paragraph of it.
                    let targets = _all(ctn, "p:spTgt")
                    guard let spid = targets.first?["spid"].flatMap(Int.init) else { return nil }
                    func paragraph(_ t: XNode) -> Int?? {
                        guard let el = t.first("p:txEl") else { return t.children.isEmpty ? .some(nil) : nil }
                        guard el.children.count == 1, let rg = el.first("p:pRg"), let st = rg["st"].flatMap(Int.init),
                              rg["end"].flatMap(Int.init) == st else { return nil }
                        return .some(st)
                    }
                    guard let first = paragraph(targets[0]),
                          targets.allSatisfy({ $0["spid"].flatMap(Int.init) == spid && paragraph($0) == first }) else { return nil }
                    // How long: the last behaviour's end (an exit's hide comes a millisecond before it).
                    let ends = _all(ctn, "p:cTn").compactMap { c -> Double? in
                        guard let d = c["dur"].flatMap(Double.init) else { return nil }
                        return d + (c.first("p:stCondLst")?.first("p:cond")?["delay"].flatMap(Double.init) ?? 0)
                    }
                    let instant = [.appear, .disappear].contains(kind)
                    var duration = instant ? 0 : ends.max().map { $0 / 1000 } ?? kind.defaultDuration
                    // Teeter's last swing ends at nine tenths of the effect's length.
                    if kind == .teeter, !ends.isEmpty { duration = (duration / 0.9 * 1000).rounded() / 1000 }
                    let delay = (ctn.first("p:stCondLst")?.first("p:cond")?["delay"].flatMap(Double.init) ?? 0) / 1000
                    var direction = ctn["presetSubtype"].flatMap(Int.init).flatMap(ShapeAnimation.Direction.init(subtype:)) ?? .bottom
                    if kind == .lines { direction = ShapeAnimation.Direction(linePreset: preset) ?? .bottom }
                    var amount = kind.defaultAmount
                    var path: String? = nil
                    switch kind {
                    case .growShrink:
                        guard let by = _all(ctn, "p:animScale").first?.first("p:by"), let x = by["x"].flatMap(Double.init),
                              by["y"].flatMap(Double.init) == x else { return nil }
                        amount = x / 100000
                    case .spin:
                        guard let by = _all(ctn, "p:animRot").first?["by"].flatMap(Double.init) else { return nil }
                        amount = by / 60000
                    case .transparency:
                        guard let set = _all(ctn, "p:set").first(where: { _all($0, "p:attrName").first?.text == "style.opacity" }),
                              let v = set.first("p:to")?.first("p:strVal")?["val"].flatMap(Double.init) else { return nil }
                        amount = v
                    case .lines, .circle, .customPath:
                        guard let p = _all(ctn, "p:animMotion").first?["path"] else { return nil }
                        path = p
                    default: break
                    }
                    out.append((spid, ShapeAnimation(shapeId: 0, paragraph: first, effect: kind, start: start,
                                                     direction: kind.hasDirection ? direction : .bottom,
                                                     duration: duration, delay: delay, amount: amount, path: path,
                                                     trigger: trigger)))
                }
            }
        }
        return out
    }

    private static func _all(_ node: XNode, _ name: String) -> [XNode] {
        node.children.flatMap { ($0.name == name ? [$0] : []) + _all($0, name) }
    }

    /// PowerPoint's timing tree for `animations`, naming shapes by
    /// `spid(shapeId)`; `textShapes` are the ids that get a build entry.
    static func write(_ animations: [ShapeAnimation], spid: (Int) -> Int?, textShapes: Set<Int>) -> String {
        var next = 3
        func id() -> Int { defer { next += 1 }; return next }
        let plan = AnimationPlan(animations)
        // A text shape's build groups: each new effect on it gets the next number; one built by paragraph shares one.
        struct Build: Equatable { var spid: Int; var byParagraph: Bool; var effect: ShapeAnimation.Effect; var trigger: Int? }
        var built: [Build] = []
        func grpId(_ a: ShapeAnimation, _ target: Int) -> Int? {
            guard textShapes.contains(a.shapeId) else { return nil }
            let b = Build(spid: target, byParagraph: a.paragraph != nil, effect: a.effect, trigger: a.trigger)
            if !b.byParagraph || !built.contains(b) { built.append(b) }
            let mine = built.filter { $0.spid == target }
            return (b.byParagraph ? mine.firstIndex(of: b) : mine.indices.last) ?? 0
        }
        func clicks(_ groups: [[AnimationPlan.Step]], autoStart: Bool, interactive: Bool) -> String {
            var clicks = ""
            for (g, group) in groups.enumerated() {
                // Steps that begin together share a sub-group.
                var subgroups: [(begin: Double, steps: [AnimationPlan.Step])] = []
                for step in group {
                    if let last = subgroups.last, abs(last.begin - step.begin) < 1e-9 {
                        subgroups[subgroups.count - 1].steps.append(step)
                    } else {
                        subgroups.append((step.begin, [step]))
                    }
                }
                let clickId = id()
                var inner = ""
                for sub in subgroups {
                    let subId = id()
                    var effects = ""
                    for step in sub.steps {
                        guard let target = spid(step.animation.shapeId) else { continue }
                        effects += _effect(step.animation, target: target, grp: grpId(step.animation, target), id: id)
                    }
                    inner += "<p:par><p:cTn id=\"\(subId)\" fill=\"hold\"><p:stCondLst><p:cond delay=\"\(_ms(sub.begin))\"/></p:stCondLst>"
                        + "<p:childTnLst>\(effects)</p:childTnLst></p:cTn></p:par>"
                }
                let auto = g == 0 && autoStart ? "<p:cond evt=\"onBegin\" delay=\"0\"><p:tn val=\"2\"/></p:cond>" : ""
                clicks += "<p:par><p:cTn id=\"\(clickId)\" fill=\"hold\"><p:stCondLst><p:cond delay=\"\(interactive ? "0" : "indefinite")\"/>\(auto)</p:stCondLst>"
                    + "<p:childTnLst>\(inner)</p:childTnLst></p:cTn></p:par>"
            }
            return clicks
        }
        var seqs = ""
        if !plan.groups.isEmpty || plan.triggers.isEmpty {
            seqs += "<p:seq concurrent=\"1\" nextAc=\"seek\"><p:cTn id=\"2\" dur=\"indefinite\" nodeType=\"mainSeq\"><p:childTnLst>"
                + clicks(plan.groups, autoStart: plan.autoStart, interactive: false) + "</p:childTnLst></p:cTn>"
                + "<p:prevCondLst><p:cond evt=\"onPrev\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst>"
                + "<p:nextCondLst><p:cond evt=\"onNext\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq>"
        }
        for t in plan.triggerOrder {
            guard let shape = spid(t) else { continue }
            let click = "<p:cond evt=\"onClick\" delay=\"0\"><p:tgtEl><p:spTgt spid=\"\(shape)\"/></p:tgtEl></p:cond>"
            seqs += "<p:seq concurrent=\"1\" nextAc=\"seek\"><p:cTn id=\"\(id())\" restart=\"whenNotActive\" fill=\"hold\" evtFilter=\"cancelBubble\" nodeType=\"interactiveSeq\">"
                + "<p:stCondLst>\(click)</p:stCondLst><p:endSync evt=\"end\" delay=\"0\"><p:rtn val=\"all\"/></p:endSync><p:childTnLst>"
                + clicks(plan.triggers[t] ?? [], autoStart: false, interactive: true)
                + "</p:childTnLst></p:cTn><p:nextCondLst>\(click)</p:nextCondLst></p:seq>"
        }
        var builds = ""
        for b in built {
            let n = built.filter { $0.spid == b.spid }.firstIndex(of: b) ?? 0
            builds += "<p:bldP spid=\"\(b.spid)\" grpId=\"\(n)\"\(b.byParagraph ? " build=\"p\"" : " animBg=\"1\"")/>"
        }
        return "<p:timing><p:tnLst><p:par><p:cTn id=\"1\" dur=\"indefinite\" restart=\"never\" nodeType=\"tmRoot\"><p:childTnLst>"
            + seqs + "</p:childTnLst></p:cTn></p:par></p:tnLst>"
            + (builds.isEmpty ? "" : "<p:bldLst>\(builds)</p:bldLst>") + "</p:timing>"
    }

    private static func _ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }

    private static func _num(_ v: Double) -> String { animationNumber(v) }

    private static func _effect(_ a: ShapeAnimation, target: Int, grp: Int?, id: () -> Int) -> String {
        let tgt = a.paragraph.map { "<p:tgtEl><p:spTgt spid=\"\(target)\"><p:txEl><p:pRg st=\"\($0)\" end=\"\($0)\"/></p:txEl></p:spTgt></p:tgtEl>" }
            ?? "<p:tgtEl><p:spTgt spid=\"\(target)\"/></p:tgtEl>"
        let dur = max(1, _ms(a.duration))
        func cond(_ delay: Int) -> String { "<p:stCondLst><p:cond delay=\"\(delay)\"/></p:stCondLst>" }
        func shown(_ value: String, delay: Int = 0) -> String {
            "<p:set><p:cBhvr><p:cTn id=\"\(id())\" dur=\"1\" fill=\"hold\">\(cond(delay))</p:cTn>\(tgt)"
                + "<p:attrNameLst><p:attrName>style.visibility</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val=\"\(value)\"/></p:to></p:set>"
        }
        func visible() -> String { shown("visible") }
        /// An exit's last step: hidden from its last millisecond on.
        func hidden() -> String { shown("hidden", delay: max(0, _ms(a.duration) - 1)) }
        func anim(_ attr: String, _ from: String, _ to: String) -> String {
            "<p:anim calcmode=\"lin\" valueType=\"num\"><p:cBhvr additive=\"base\"><p:cTn id=\"\(id())\" dur=\"\(dur)\" fill=\"hold\"/>\(tgt)"
                + "<p:attrNameLst><p:attrName>\(attr)</p:attrName></p:attrNameLst></p:cBhvr><p:tavLst>"
                + "<p:tav tm=\"0\"><p:val><p:strVal val=\"\(from)\"/></p:val></p:tav><p:tav tm=\"100000\"><p:val><p:strVal val=\"\(to)\"/></p:val></p:tav></p:tavLst></p:anim>"
        }
        func filter(_ f: String, _ transition: String = "in") -> String {
            "<p:animEffect transition=\"\(transition)\" filter=\"\(f)\"><p:cBhvr><p:cTn id=\"\(id())\" dur=\"\(dur)\"/>\(tgt)</p:cBhvr></p:animEffect>"
        }
        func rot(_ by: Double, _ d: Int, delay: Int? = nil) -> String {
            "<p:animRot by=\"\(Int((by * 60000).rounded()))\"><p:cBhvr><p:cTn id=\"\(id())\" dur=\"\(max(1, d))\" fill=\"hold\">\(delay.map(cond) ?? "")</p:cTn>\(tgt)"
                + "<p:attrNameLst><p:attrName>r</p:attrName></p:attrNameLst></p:cBhvr></p:animRot>"
        }
        func scale(_ by: Double, _ d: Int, autoRev: Bool = false) -> String {
            let n = Int((by * 100000).rounded())
            return "<p:animScale><p:cBhvr><p:cTn id=\"\(id())\" dur=\"\(max(1, d))\"\(autoRev ? " autoRev=\"1\"" : "") fill=\"hold\"/>\(tgt)</p:cBhvr>"
                + "<p:by x=\"\(n)\" y=\"\(n)\"/></p:animScale>"
        }
        let effectId = id()
        var subtype = 0
        var body = ""
        var extra = ""
        switch a.effect {
        case .appear:
            body = visible()
        case .fade:
            body = visible() + filter("fade")
        case .flyIn:
            subtype = a.direction.subtype
            let (x, y): (String, String) = {
                switch a.direction {
                case .bottom: return ("#ppt_x", "1+#ppt_h/2")
                case .top: return ("#ppt_x", "0-#ppt_h/2")
                case .left: return ("0-#ppt_w/2", "#ppt_y")
                case .right: return ("1+#ppt_w/2", "#ppt_y")
                }
            }()
            body = visible() + anim("ppt_x", x, "#ppt_x") + anim("ppt_y", y, "#ppt_y")
        case .wipe:
            subtype = a.direction.subtype
            let towards: String = {
                switch a.direction {
                case .bottom: return "up"
                case .top: return "down"
                case .left: return "right"
                case .right: return "left"
                }
            }()
            body = visible() + filter("wipe(\(towards))")
        case .zoom:
            subtype = 16
            body = visible() + anim("ppt_w", "0", "#ppt_w") + anim("ppt_h", "0", "#ppt_h") + filter("fade")
        case .disappear:
            body = shown("hidden")
        case .fadeOut:
            body = filter("fade", "out") + hidden()
        case .flyOut:
            subtype = a.direction.subtype
            let (x, y): (String, String) = {
                switch a.direction {
                case .bottom: return ("ppt_x", "1+ppt_h/2")
                case .top: return ("ppt_x", "0-ppt_h/2")
                case .left: return ("0-ppt_w/2", "ppt_y")
                case .right: return ("1+ppt_w/2", "ppt_y")
                }
            }()
            body = anim("ppt_x", "ppt_x", x) + anim("ppt_y", "ppt_y", y) + hidden()
        case .wipeOut:
            subtype = a.direction.subtype
            let towards: String = {
                switch a.direction {
                case .bottom: return "down"
                case .top: return "up"
                case .left: return "left"
                case .right: return "right"
                }
            }()
            body = filter("wipe(\(towards))", "out") + hidden()
        case .zoomOut:
            subtype = 32
            body = anim("ppt_w", "ppt_w", "0") + anim("ppt_h", "ppt_h", "0") + filter("fade", "out") + hidden()
        case .pulse:
            body = "<p:animEffect transition=\"out\" filter=\"fade\"><p:cBhvr><p:cTn id=\"\(id())\" dur=\"\(dur)\" tmFilter=\"0, 0; .2, .5; .8, .5; 1, 0\"/>\(tgt)</p:cBhvr></p:animEffect>"
                + scale(1.05, dur / 2, autoRev: true)
        case .spin:
            body = rot(a.amount, dur)
        case .growShrink:
            body = scale(a.amount, dur)
        case .teeter:
            // Two degrees each way, twice: a tenth of the time out, a fifth for each swing, a fifth back.
            let tenth = dur / 10
            body = rot(2, tenth, delay: 0) + rot(-4, 2 * tenth, delay: tenth) + rot(4, 2 * tenth, delay: 3 * tenth)
                + rot(-4, 2 * tenth, delay: 5 * tenth) + rot(2, 2 * tenth, delay: 7 * tenth)
        case .transparency:
            let v = _num(a.amount)
            body = "<p:set><p:cBhvr rctx=\"PPT\"><p:cTn id=\"\(id())\" dur=\"indefinite\"/>\(tgt)"
                + "<p:attrNameLst><p:attrName>style.opacity</p:attrName></p:attrNameLst></p:cBhvr><p:to><p:strVal val=\"\(v)\"/></p:to></p:set>"
                + "<p:animEffect filter=\"image\" prLst=\"opacity: \(v) \"><p:cBhvr rctx=\"IE\"><p:cTn id=\"\(id())\" dur=\"indefinite\"/>\(tgt)</p:cBhvr></p:animEffect>"
        case .lines, .circle, .customPath:
            extra = " accel=\"50000\" decel=\"50000\""
            body = "<p:animMotion origin=\"layout\" path=\"\(_escape(a.path ?? "M 0 0 E"))\" pathEditMode=\"relative\" rAng=\"0\">"
                + "<p:cBhvr><p:cTn id=\"\(id())\" dur=\"\(dur)\" fill=\"hold\"/>\(tgt)"
                + "<p:attrNameLst><p:attrName>ppt_x</p:attrName><p:attrName>ppt_y</p:attrName></p:attrNameLst></p:cBhvr></p:animMotion>"
        }
        let grpId = grp.map { " grpId=\"\($0)\"" } ?? ""
        return "<p:par><p:cTn id=\"\(effectId)\" presetID=\"\(a.effect.presetID(a.direction))\" presetClass=\"\(a.effect.kind.presetClass)\" presetSubtype=\"\(subtype)\"\(extra) fill=\"hold\"\(grpId) nodeType=\"\(a.start.nodeType)\">"
            + "<p:stCondLst><p:cond delay=\"\(_ms(a.delay))\"/></p:stCondLst><p:childTnLst>\(body)</p:childTnLst></p:cTn></p:par>"
    }

    private static func _escape(_ s: String) -> String {
        var out = ""
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case "\"": out += "&quot;"
            default: out.append(ch)
            }
        }
        return out
    }
}

/// A number as the timing XML writes it: up to five decimals, no trailing zeros ("0.5", "-0.25", "1").
func animationNumber(_ v: Double) -> String {
    let n = Int((abs(v) * 100000).rounded())
    var frac = String(n % 100000)
    while frac.count < 5 { frac = "0" + frac }
    while frac.hasSuffix("0") { frac.removeLast() }
    let sign = v < 0 && n > 0 ? "-" : ""
    return sign + String(n / 100000) + (frac.isEmpty ? "" : "." + frac)
}
