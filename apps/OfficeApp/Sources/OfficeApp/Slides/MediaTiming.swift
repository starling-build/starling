// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// The `p:timing` PowerPoint writes for a sound or movie on a slide, and the Playback settings it holds.
///
/// "When Clicked On" (PowerPoint's insert): an interactive sequence that plays the clip from the start when
/// it is clicked, and a `p:video` / `p:audio` node begun by it. "In Click Sequence" and "Automatically": a
/// `mediacall` effect in the main sequence (a click effect, or after the previous step), the media node, and
/// an interactive sequence that pauses and resumes on a click. The node's `p:cMediaNode` holds volume, mute,
/// hide while not playing and play across slides; its `p:cTn` loop (`repeatCount`) and rewind (`fill="remove"`).
/// (PowerPoint's own copies, one per setting: test/lab/playback/word-win.)
enum MediaTiming {
    struct Clip {
        var spid: Int
        var isVideo: Bool
        var playback: MediaPlayback
    }

    // MARK: Reading

    /// The settings `timing` holds for the clip with shape id `spid`; the rest of `p` is left as it is.
    static func read(_ timing: XNode, spid: Int, into p: inout MediaPlayback) {
        guard let kids = _root(timing)?.first("p:childTnLst") else { return }
        guard let node = kids.children.first(where: { _isMediaNode($0, spid) }),
              let media = node.first("p:cMediaNode") else { return }
        p.volume = media["vol"].flatMap { Int($0) } ?? 50000
        p.mute = _on(media["mute"])
        p.hideWhenStopped = media["showWhenStopped"].map { !_on($0) } ?? false
        p.acrossSlides = (media["numSld"].flatMap { Int($0) } ?? 1) > 1
        let ctn = media.first("p:cTn")
        p.loop = ctn?["repeatCount"] == "indefinite"
        p.rewind = ctn?["fill"] == "remove"
        p.start = .clickedOn
        if let main = _mainSeq(kids) {
            for effect in main.descendants("p:cTn") where effect["presetClass"] == "mediacall" && effect["presetID"] == "1"
                && _targets(effect, spid) {
                p.start = effect["nodeType"] == "clickEffect" ? .inSequence : .automatically
            }
        }
    }

    // MARK: Writing

    /// `timing` (empty for a slide without one) with `clips`' timing written as PowerPoint writes it: whatever
    /// the tree held for each clip before is taken out first, so an edited clip's settings replace its old ones.
    static func apply(_ clips: [Clip], to timing: String) -> String {
        guard !clips.isEmpty else { return timing }
        let source = timing.isEmpty
            ? "<p:timing><p:tnLst><p:par><p:cTn id=\"1\" dur=\"indefinite\" restart=\"never\" nodeType=\"tmRoot\"><p:childTnLst/></p:cTn></p:par></p:tnLst></p:timing>"
            : timing
        guard let tree = MiniXML.parse(Array(source.utf8)), let root = _root(tree) else { return timing }
        let kids: XNode
        if let k = root.first("p:childTnLst") { kids = k } else {
            kids = XNode(name: "p:childTnLst", attrs: [:])
            root.children.append(kids)
        }
        for c in clips { _remove(c.spid, from: kids) }
        var id = tree.descendants("p:cTn").compactMap { $0["id"].flatMap { Int($0) } }.max() ?? 1
        func next() -> Int { id += 1; return id }
        for c in clips { _add(c, to: kids, next: next) }
        if let main = _mainSeq(kids), (main.first("p:cTn")?.first("p:childTnLst")?.children ?? []).isEmpty {
            kids.children.removeAll { $0 === main }
        }
        return PptxXML.serialize(tree)
    }

    private static func _add(_ c: Clip, to kids: XNode, next: () -> Int) {
        let p = c.playback
        let target = "<p:tgtEl><p:spTgt spid=\"\(c.spid)\"/></p:tgtEl>"
        func nodes(_ xml: String) -> [XNode] {
            MiniXML.parse(Array(("<r>" + xml + "</r>").utf8))?.children ?? []
        }
        func media(seq: Int?) -> String {
            var attrs = " vol=\"\(p.volume)\""
            if p.mute { attrs += " mute=\"1\"" }
            if p.acrossSlides { attrs += " numSld=\"999\"" }
            if p.hideWhenStopped { attrs += " showWhenStopped=\"0\"" }
            let tag = c.isVideo ? "p:video" : "p:audio"
            let begin = seq.map { "<p:cond evt=\"onBegin\" delay=\"0\"><p:tn val=\"\($0)\"/></p:cond>" } ?? ""
            let end = seq == nil ? "" : "<p:endCondLst><p:cond evt=\"onStopAudio\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:endCondLst>"
            return "<\(tag)><p:cMediaNode\(attrs)><p:cTn id=\"\(next())\"\(p.loop ? " repeatCount=\"indefinite\"" : "")"
                + " fill=\"\(p.rewind ? "remove" : "hold")\"\(c.isVideo ? " display=\"0\"" : "")>"
                + "<p:stCondLst><p:cond delay=\"indefinite\"/>\(begin)</p:stCondLst>\(end)</p:cTn>\(target)</p:cMediaNode></\(tag)>"
        }
        func call(_ cmd: String, preset: Int?, nodeType: String?) -> String {
            let head = preset.map { " presetID=\"\($0)\" presetClass=\"mediacall\" presetSubtype=\"0\"" } ?? ""
            let effect = preset == nil ? 0 : next()
            let inner = "<p:cmd type=\"call\" cmd=\"\(cmd)\"><p:cBhvr><p:cTn id=\"\(next())\" dur=\"1\" fill=\"hold\"/>\(target)</p:cBhvr></p:cmd>"
            if preset == nil { return inner }
            return "<p:par><p:cTn id=\"\(effect)\"\(head) fill=\"hold\"\(nodeType.map { " nodeType=\"\($0)\"" } ?? "")>"
                + "<p:stCondLst><p:cond delay=\"0\"/></p:stCondLst><p:childTnLst>\(inner)</p:childTnLst></p:cTn></p:par>"
        }
        // Numbered outside in, as PowerPoint numbers them.
        func hold(_ delay: String, _ body: @autoclosure () -> String) -> String {
            let id = next()
            return "<p:par><p:cTn id=\"\(id)\" fill=\"hold\"><p:stCondLst><p:cond delay=\"\(delay)\"/></p:stCondLst><p:childTnLst>\(body())</p:childTnLst></p:cTn></p:par>"
        }
        func interactive(_ body: (Int) -> String, endSync: Bool) -> String {
            let seq = next()
            return "<p:seq concurrent=\"1\" nextAc=\"seek\"><p:cTn id=\"\(seq)\" restart=\"whenNotActive\" fill=\"hold\" evtFilter=\"cancelBubble\" nodeType=\"interactiveSeq\">"
                + "<p:stCondLst><p:cond evt=\"onClick\" delay=\"0\">\(target)</p:cond></p:stCondLst>"
                + (endSync ? "<p:endSync evt=\"end\" delay=\"0\"><p:rtn val=\"all\"/></p:endSync>" : "")
                + "<p:childTnLst>\(body(seq))</p:childTnLst></p:cTn>"
                + "<p:nextCondLst><p:cond evt=\"onClick\" delay=\"0\">\(target)</p:cond></p:nextCondLst></p:seq>"
        }
        switch p.start {
        case .clickedOn:
            // The node is begun by the sequence, so the sequence's id comes first.
            var seqId = 0
            let seq = interactive({ s in seqId = s; return hold("0", hold("0", call("playFrom(0.0)", preset: nil, nodeType: nil))) }, endSync: false)
            kids.children += nodes(seq) + nodes(media(seq: seqId))
        case .inSequence, .automatically:
            if _mainSeq(kids) == nil {
                let m = nodes("<p:seq concurrent=\"1\" nextAc=\"seek\"><p:cTn id=\"\(next())\" dur=\"indefinite\" nodeType=\"mainSeq\"><p:childTnLst/></p:cTn>"
                    + "<p:prevCondLst><p:cond evt=\"onPrev\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:prevCondLst>"
                    + "<p:nextCondLst><p:cond evt=\"onNext\" delay=\"0\"><p:tgtEl><p:sldTgt/></p:tgtEl></p:cond></p:nextCondLst></p:seq>")
                kids.children.insert(contentsOf: m, at: 0)
            }
            guard let main = _mainSeq(kids), let mainCTn = main.first("p:cTn") else { return }
            let clicks: XNode
            if let l = mainCTn.first("p:childTnLst") { clicks = l } else {
                clicks = XNode(name: "p:childTnLst", attrs: [:])
                mainCTn.children.append(clicks)
            }
            let groups = clicks.all("p:par")
            if p.start == .automatically, let last = groups.last, let lastKids = last.first("p:cTn")?.first("p:childTnLst") {
                // After the previous step: in the last click's group, when that group's last effect ends.
                let end = _groupEnd(last)
                lastKids.children += nodes(hold("\(end)", call("playFrom(0.0)", preset: 1, nodeType: "afterEffect")))
            } else if p.start == .automatically {
                // The first step: begins with the slide.
                let clickId = next()
                let body = hold("0", call("playFrom(0.0)", preset: 1, nodeType: "afterEffect"))
                clicks.children += nodes("<p:par><p:cTn id=\"\(clickId)\" fill=\"hold\"><p:stCondLst><p:cond delay=\"indefinite\"/>"
                    + "<p:cond evt=\"onBegin\" delay=\"0\"><p:tn val=\"\(mainCTn["id"] ?? "2")\"/></p:cond></p:stCondLst>"
                    + "<p:childTnLst>\(body)</p:childTnLst></p:cTn></p:par>")
            } else {
                clicks.children += nodes(hold("indefinite", hold("0", call("playFrom(0.0)", preset: 1, nodeType: "clickEffect"))))
            }
            kids.children += nodes(media(seq: nil))
            kids.children += nodes(interactive({ _ in hold("0", hold("0", call("togglePause", preset: 2, nodeType: "clickEffect"))) }, endSync: true))
        }
    }

    /// Takes out the clip's media node, the interactive sequence a click on it runs (when that sequence only
    /// commands the clip), and its main-sequence `mediacall` effects, with any group they leave empty.
    private static func _remove(_ spid: Int, from kids: XNode) {
        kids.children.removeAll { n in
            if _isMediaNode(n, spid) { return true }
            guard n.name == "p:seq", let ctn = n.first("p:cTn"), ctn["nodeType"] == "interactiveSeq",
                  let trigger = ctn.first("p:stCondLst")?.first("p:cond"), _targets(trigger, spid) else { return false }
            let commands = ctn.descendants("p:cmd")
            let behaviours = ["p:set", "p:anim", "p:animEffect", "p:animMotion", "p:animScale", "p:animRot", "p:animClr", "p:audio", "p:video"]
            return !commands.isEmpty && commands.allSatisfy { _targets($0, spid) }
                && !behaviours.contains { !ctn.descendants($0).isEmpty }
        }
        guard let clicks = _mainSeq(kids)?.first("p:cTn")?.first("p:childTnLst") else { return }
        for click in clicks.all("p:par") {
            guard let subs = click.first("p:cTn")?.first("p:childTnLst") else { continue }
            for sub in subs.all("p:par") {
                guard let effects = sub.first("p:cTn")?.first("p:childTnLst") else { continue }
                effects.children.removeAll { e in
                    guard let c = e.first("p:cTn") else { return false }
                    return c["presetClass"] == "mediacall" && _targets(c, spid)
                }
            }
            subs.children.removeAll { ($0.first("p:cTn")?.first("p:childTnLst")?.children ?? []).isEmpty }
        }
        clicks.children.removeAll { ($0.first("p:cTn")?.first("p:childTnLst")?.children ?? []).isEmpty }
    }

    /// When a click's group of effects ends, in ms: each sub-group's start plus its longest effect.
    private static func _groupEnd(_ click: XNode) -> Int {
        var end = 0
        for sub in click.first("p:cTn")?.first("p:childTnLst")?.all("p:par") ?? [] {
            guard let ctn = sub.first("p:cTn") else { continue }
            let begin = _delay(ctn)
            var longest = 0
            for effect in ctn.first("p:childTnLst")?.all("p:par") ?? [] {
                guard let e = effect.first("p:cTn") else { continue }
                let span = _timed(e).compactMap { t in t["dur"].flatMap { Int($0) }.map { $0 + _delay(t) } }.max() ?? 0
                longest = max(longest, _delay(e) + span)
            }
            end = max(end, begin + longest)
        }
        return end
    }

    /// The timed nodes under an effect, leaving out `p:set` steps: a set's 1 ms switches a property and is
    /// not a length (PowerPoint starts an After Previous clip at 0 after an Appear, at 2000 after a 2 s fade;
    /// lab playback2).
    private static func _timed(_ n: XNode) -> [XNode] {
        n.children.flatMap { c -> [XNode] in c.name == "p:set" ? [] : (c.name == "p:cTn" ? [c] : []) + _timed(c) }
    }

    private static func _delay(_ ctn: XNode) -> Int {
        ctn.first("p:stCondLst")?.first("p:cond")?["delay"].flatMap { Int($0) } ?? 0
    }

    private static func _root(_ timing: XNode) -> XNode? {
        guard let r = timing.first("p:tnLst")?.first("p:par")?.first("p:cTn"), r["nodeType"] == "tmRoot" else { return nil }
        return r
    }

    private static func _mainSeq(_ kids: XNode) -> XNode? {
        kids.all("p:seq").first { $0.first("p:cTn")?["nodeType"] == "mainSeq" }
    }

    private static func _isMediaNode(_ n: XNode, _ spid: Int) -> Bool {
        (n.name == "p:video" || n.name == "p:audio")
            && n.first("p:cMediaNode")?.first("p:tgtEl")?.first("p:spTgt")?["spid"] == String(spid)
    }

    private static func _targets(_ n: XNode, _ spid: Int) -> Bool {
        n.descendants("p:spTgt").contains { $0["spid"] == String(spid) }
    }

    private static func _on(_ v: String?) -> Bool { v == "1" || v == "true" }

    // MARK: The picture's `p14:media`

    /// The `p14:media` element's trim and fade, in PowerPoint's order.
    static func mediaChildren(_ p: MediaPlayback) -> String {
        var out = ""
        if p.trimStart > 0 || p.trimEnd > 0 {
            out += "<p14:trim" + (p.trimStart > 0 ? " st=\"\(p.trimStart)\"" : "") + (p.trimEnd > 0 ? " end=\"\(p.trimEnd)\"" : "") + "/>"
        }
        if p.fadeIn > 0 || p.fadeOut > 0 {
            out += "<p14:fade" + (p.fadeIn > 0 ? " in=\"\(p.fadeIn)\"" : "") + (p.fadeOut > 0 ? " out=\"\(p.fadeOut)\"" : "") + "/>"
        }
        return out
    }

    /// A kept picture's XML with its `p14:media` trim and fade replaced by `p`'s (its other children kept).
    static func patchMedia(_ xml: String, _ p: MediaPlayback) -> String {
        guard let open = xml.rangeOfSubstring("<p14:media"),
              let close = xml.rangeOfSubstring(">", in: open.upperBound..<xml.endIndex) else { return xml }
        let selfClosing = xml[xml.index(before: close.lowerBound)] == "/"
        var out = xml
        if selfClosing {
            let added = mediaChildren(p)
            guard !added.isEmpty else { return xml }
            let slash = xml.index(before: close.lowerBound)
            out.replaceSubrange(slash..<close.upperBound, with: ">" + added + "</p14:media>")
            return out
        }
        guard let end = xml.rangeOfSubstring("</p14:media>", in: close.upperBound..<xml.endIndex) else { return xml }
        var inner = String(xml[close.upperBound..<end.lowerBound])
        for tag in ["p14:trim", "p14:fade"] {
            guard let a = inner.rangeOfSubstring("<\(tag)") else { continue }
            if let b = inner.rangeOfSubstring("/>", in: a.upperBound..<inner.endIndex) { inner.removeSubrange(a.lowerBound..<b.upperBound) }
        }
        out.replaceSubrange(close.upperBound..<end.lowerBound, with: mediaChildren(p) + inner)
        return out
    }
}
