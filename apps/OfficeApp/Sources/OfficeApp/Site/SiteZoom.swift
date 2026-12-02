import Foundation

// The reader's zoom (docs/plans/site.md, "A blog"): a few fixed steps, two
// fitting modes, and the arithmetic for pinch and Ctrl/Cmd + wheel. Pure
// numbers, so the steps are testable without a screen.

enum SiteZoom: Equatable {
    case fitWidth
    case fitPage
    case percent(Double)   // 1.0 = 100%

    static let steps: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
    static let lowest = 0.5
    static let highest = 3.0

    /// The scale to draw at. `fitWidth`/`fitPage` come from the room.
    func scale(room: (width: Double, height: Double), page: (width: Double, height: Double)) -> Double {
        switch self {
        case .percent(let p): return SiteZoom.clamp(p)
        case .fitWidth:
            guard page.width > 0, room.width > 0 else { return 1 }
            return SiteZoom.clamp(room.width / page.width)
        case .fitPage:
            guard page.width > 0, page.height > 0, room.width > 0, room.height > 0 else { return 1 }
            return SiteZoom.clamp(min(room.width / page.width, room.height / page.height))
        }
    }

    /// The scale the document is LAID OUT at. Page view always lays out at 100% and magnifies when drawn
    /// (`SiteScaledBox`), so no zoom can move a line or a page break; only flow view lays out to the zoom.
    static func layoutScale(paged: Bool, zoom: Double) -> Double { paged ? 1.0 : clamp(zoom) }

    static func clamp(_ s: Double) -> Double { min(highest, max(lowest, s)) }

    /// The next step above `current` (stays at the top step).
    static func zoomedIn(from current: Double) -> Double {
        steps.first { $0 > current + 0.005 } ?? highest
    }

    /// The next step below `current` (stays at the bottom step).
    static func zoomedOut(from current: Double) -> Double {
        steps.last { $0 < current - 0.005 } ?? lowest
    }

    /// A pinch: the scale when the gesture began times the gesture's scale.
    static func pinched(from start: Double, by gesture: Double) -> Double {
        clamp(start * max(0.1, gesture))
    }

    /// Ctrl/Cmd + wheel: a notch (negative delta = scroll up) is 10%; a
    /// trackpad's small deltas add up smoothly.
    static func wheeled(from current: Double, deltaY: Double) -> Double {
        let notch = max(-3, min(3, deltaY / 100))
        return clamp(current * (1 - 0.1 * notch))
    }

    /// "125%".
    static func label(_ scale: Double) -> String { "\(Int((scale * 100).rounded()))%" }
}
