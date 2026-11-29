import Foundation
import Flutter
import FlutterSwiftBridge

/// One clip playing: its player, with the Playback tab's settings applied as it runs (the trimmed start and
/// end, the volume and its fades, loop and rewind), and its video frames decoded for drawing. The slide
/// show and the editor's Play both use it.
final class ClipPlayer {
    let player: MediaPlayer
    private(set) var playback: MediaPlayback
    private var _sought = false
    /// The video frame last decoded (nil before the first, and after a rewind: the poster shows).
    private(set) var frame: Image?
    private var _decoding = false
    private var _generation = 0

    /// Writes the clip where the player can read it and starts it; nil without a player on this platform.
    init?(_ shape: SlideShape) {
        guard let clip = shape.media else { return nil }
        #if os(WASI)
        return nil
        #else
        guard let player = makeMediaPlayer() else { return nil }
        #if os(iOS)
        // (An app has no home directory to cache in: the sandbox's temporary folder holds the clip while it plays.)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("starling-office-media")
        #else
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/starling-office/media")
        #endif
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("clip-\(shape.id).\(clip.fileExtension)")
        guard (try? clip.data.write(to: file)) != nil else { return nil }
        self.player = player
        self.playback = clip.playback
        player.volume = Self.volume(clip.playback, at: 0, start: 0, end: .infinity)
        player.open(url: file.absoluteString)
        #endif
    }

    var isPlaying: Bool { player.status == .playing || player.status == .loading }

    func toggle() { if isPlaying { player.pause() } else { player.play() } }

    func stop() {
        _generation += 1
        player.stop()
        frame = nil
    }

    /// The clip's volume at `pos` seconds: its level (0 muted), faded in after the trimmed start and out
    /// before the trimmed end.
    static func volume(_ p: MediaPlayback, at pos: Double, start: Double, end: Double) -> Double {
        var v = p.mute ? 0 : min(1, Double(p.volume) / 100000)
        if p.fadeIn > 0 { v *= min(1, max(0, (pos - start) / (Double(p.fadeIn) / 1000))) }
        if p.fadeOut > 0, end.isFinite { v *= min(1, max(0, (end - pos) / (Double(p.fadeOut) / 1000))) }
        return v
    }

    /// One tick (about thirty a second): applies the settings, and decodes a due video frame, calling
    /// `changed` when one is ready or the poster should show again.
    func tick(_ playback: MediaPlayback, changed: @escaping () -> Void) {
        self.playback = playback
        let duration = player.duration
        if duration > 0 {
            let start = Double(playback.trimStart) / 1000, end = max(start, duration - Double(playback.trimEnd) / 1000)
            if !_sought {
                _sought = true
                if start > 0 { player.seek(to: start) }
            }
            let pos = player.position
            let v = Self.volume(playback, at: pos, start: start, end: end)
            if player.volume != v { player.volume = v }
            if player.status == .ended || (player.status == .playing && playback.trimEnd > 0 && pos >= end) {
                if playback.loop {
                    player.seek(to: start)
                    player.play()
                } else {
                    player.pause()
                    if playback.rewind {
                        player.seek(to: start)
                        _generation += 1
                        _decoding = false
                        frame = nil
                        changed()
                        return
                    }
                }
            }
        }
        guard !_decoding, let f = player.pollFrame() else { return }
        _decoding = true
        let gen = _generation
        decodeImageFromPixels(f.pixels, width: f.width, height: f.height, format: .rgba8888, callback: { [weak self] image in
            DispatchQueue.main.async {
                guard let self, self._generation == gen else { return }
                self._decoding = false
                self.frame = image
                changed()
            }
        })
    }
}
