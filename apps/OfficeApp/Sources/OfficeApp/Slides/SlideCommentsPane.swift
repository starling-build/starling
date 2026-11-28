import Flutter
import OfficeText
import FlutterSwiftBridge

/// Review > Show Comments (Slides): the current slide's threads, as PowerPoint's Comments pane lists them.
/// Each shows what it is on (the slide or a shape), who wrote what and when, and Reply, Resolve (Reopen once
/// resolved) and Delete thread; a reply has its own delete. New opens a box at the top; Enter posts.
/// The Sheets pane's design (Sheets/Threads.swift), with the text typed in place rather than in a flyout.
final class SlideCommentsPane: StatefulWidget {
    let deck: DeckController
    /// Bumped by Review > New Comment: a new value opens the new-comment box.
    let compose: Int
    let onClose: () -> Void

    init(key: Key? = nil, deck: DeckController, compose: Int, onClose: @escaping () -> Void) {
        self.deck = deck
        self.compose = compose
        self.onClose = onClose
        super.init(key: key)
    }

    override func createState() -> State<StatefulWidget> { SlideCommentsPaneState() }
}

final class SlideCommentsPaneState: State<StatefulWidget> {
    private var _w: SlideCommentsPane { widget as! SlideCommentsPane }
    private var deck: DeckController { _w.deck }
    private var _composing = false
    private var _composeSeen = 0
    private let _newText = TextEditingController()
    /// The thread being answered, and its box.
    private var _replyTo: Int? = nil
    private let _replyText = TextEditingController()

    private func _post() {
        let text = _newText.text
        _newText.text = ""
        if !text.trimmedSpaces.isEmpty { deck.newComment(text) }
        setState { _composing = false }
    }

    private func _postReply(_ k: Int) {
        let text = _replyText.text
        _replyText.text = ""
        if !text.trimmedSpaces.isEmpty { deck.replyComment(slide: deck.current, thread: k, text) }
        setState { _replyTo = nil }
    }

    override func build(_ context: any BuildContext) -> Widget {
        let fluent = FluentTheme.of(context)
        if _w.compose != _composeSeen {
            _composeSeen = _w.compose
            _composing = true
            _replyTo = nil
        }
        let gap: (Double) -> Widget = { SizedBox(width: nil, height: $0, child: nil) }
        let caption = fluent.typography.caption
        var list: [Widget] = [Row(children: [
            Expanded(child: Text("Comments", style: fluent.typography.bodyStrong)),
            Button(key: ValueKey("scmt-new"), onPressed: { [weak self] in self?.setState { self?._composing = true; self?._replyTo = nil } },
                   child: Text("New")),
            SizedBox(width: 4, height: nil, child: nil),
            Button(key: ValueKey("scmt-close"), onPressed: _w.onClose, child: Text("✕")),
        ]), gap(8)]
        if _composing {
            list.append(SizedBox(width: nil, height: 32, child: FluentTextBox(
                key: ValueKey("scmt-new-box"), controller: _newText,
                onSubmitted: { [weak self] _ in self?._post() }, autofocus: true)))
            list.append(gap(4))
            list.append(Row(children: [
                Button(key: ValueKey("scmt-post"), onPressed: { [weak self] in self?._post() }, child: Text("Post")),
                SizedBox(width: 6, height: nil, child: nil),
                Button(key: ValueKey("scmt-cancel"), onPressed: { [weak self] in self?._newText.text = ""; self?.setState { self?._composing = false } },
                       child: Text("Cancel")),
            ]))
            list.append(gap(8))
        }
        let i = deck.current
        let threads = deck.commentThreads(i)
        if threads.isEmpty && !_composing {
            list.append(Text(deck.commentCount == 0 ? "No comments yet" : "No comments on this slide", style: caption))
        }
        let shapes = deck.slides.indices.contains(i) ? deck.slides[i].shapes : []
        for (k, t) in threads.enumerated() {
            let shape = t.shapeId.flatMap { id in shapes.first { $0.id == id } }
            var card: [Widget] = [Row(children: [
                Expanded(child: shape.map { s in
                    HyperlinkButton(key: ValueKey("scmt-go-\(k)"), onPressed: { [deck] in deck.selectShapes([s]) }, child: Text(s.name)) as Widget
                } ?? Text("Slide \(i + 1)", style: caption)),
                t.resolved ? Text("Resolved", style: caption) : SizedBox(width: 0, height: 0, child: nil),
            ])]
            func entry(_ c: SlideComment, reply r: Int?) {
                card.append(Row(children: [
                    Expanded(child: Text(c.author.isEmpty ? "Unknown" : c.author, style: fluent.typography.bodyStrong)),
                    r.map { r in
                        FlatButton(child: Text("✕", style: caption), tip: "Delete reply") { [deck] in
                            deck.deleteReply(slide: i, thread: k, reply: r)
                        } as Widget
                    } ?? SizedBox(width: 0, height: 0, child: nil),
                ]))
                if !c.created.isEmpty { card.append(Text(Self.when(c.created), style: caption)) }
                card.append(Text(c.text, style: t.resolved ? caption : fluent.typography.body))
                card.append(gap(4))
            }
            entry(t.top, reply: nil)
            for (r, c) in t.replies.enumerated() { entry(c, reply: r) }
            if _replyTo == k {
                card.append(SizedBox(width: nil, height: 32, child: FluentTextBox(
                    key: ValueKey("scmt-reply-box-\(k)"), controller: _replyText,
                    onSubmitted: { [weak self] _ in self?._postReply(k) }, autofocus: true)))
                card.append(gap(4))
            }
            card.append(Row(children: [
                Button(key: ValueKey("scmt-reply-\(k)"), onPressed: t.resolved ? nil : { [weak self] in
                    guard let self else { return }
                    if self._replyTo == k { self._postReply(k) } else { self.setState { self._replyTo = k; self._composing = false } }
                }, child: Text(_replyTo == k ? "Post" : "Reply")),
                SizedBox(width: 6, height: nil, child: nil),
                Button(key: ValueKey("scmt-resolve-\(k)"), onPressed: { [deck] in deck.resolveComment(slide: i, thread: k, !t.resolved) },
                       child: Text(t.resolved ? "Reopen" : "Resolve")),
                SizedBox(width: 6, height: nil, child: nil),
                Button(key: ValueKey("scmt-delete-\(k)"), onPressed: { [weak self, deck] in
                    self?._replyTo = nil
                    deck.deleteComment(slide: i, thread: k)
                }, child: Text("Delete thread")),
            ]))
            let picked = shape.map { s in deck.selection.contains { $0 === s } } ?? false
            list.append(ColoredBox(color: picked ? fluent.accentColor.defaultBrushFor(fluent.brightness).withOpacity(0.10) : Color(0x00000000),
                                   child: Padding(padding: EdgeInsets(all: 6), child: Column(crossAxisAlignment: .stretch, children: card))))
            list.append(gap(8))
        }
        return SizedBox(width: 300, height: nil, child: ColoredBox(color: fluent.scaffoldBackgroundColor,
            child: Padding(padding: EdgeInsets(all: 10), child: SingleChildScrollView(child: Column(crossAxisAlignment: .stretch, children: list)))))
    }

    /// "2025-11-17T13:30:15.959" as "2025-11-17 13:30".
    static func when(_ stamp: String) -> String {
        let s = Array(stamp)
        guard s.count >= 16, s[10] == "T" else { return stamp }
        return String(s[0..<10]) + " " + String(s[11..<16])
    }
}
