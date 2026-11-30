// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// The arithmetic of looking at a page through a window that pans and zooms: where the scroll offset must go so the
// point of the page under the fingers stays under them while the zoom changes, and how far a page wider than its
// window can pan. Pure, so it is tested without a screen. One axis at a time: `start` is where the content begins in
// the window at zero scroll (the top padding, or the page's left edge), `mid` where the fingers' midpoint is.

public enum PinchView {
    /// The point of the content (at the current zoom) that is under `mid`.
    public static func canvas(mid: Double, start: Double, scroll: Double) -> Double { mid - start + scroll }

    /// The scroll that puts `canvas` under `mid`.
    public static func scroll(canvas: Double, mid: Double, start: Double) -> Double { canvas + start - mid }

    /// The scroll after the zoom changed by `ratio` about `mid`, so the content point under `mid` stays there.
    public static func zoomed(scroll: Double, ratio: Double, mid: Double, start: Double) -> Double {
        Self.scroll(canvas: canvas(mid: mid, start: start, scroll: scroll) * ratio, mid: mid, start: start)
    }

    /// How far a content `extent` wide (or tall), with `gutter` of room kept at each end, can pan in a window of
    /// `viewport`: nothing when it fits.
    public static func range(extent: Double, gutter: Double, viewport: Double) -> Double {
        max(0, extent + 2 * gutter - viewport)
    }

    /// `scroll` held to 0...`range`.
    public static func clamped(_ scroll: Double, range: Double) -> Double { max(0, min(scroll, range)) }
}
