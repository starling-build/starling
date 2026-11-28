#if os(macOS)  // ScriptedInput is the Mac driver; it does not exist on Linux
import XCTest
@testable import OfficeApp

/// The driver's script reader: the text of a `type` line keeps its trailing spaces.
final class ScriptedInputTests: XCTestCase {
    func testATypeLineKeepsItsTrailingSpace() {
        let lines = ScriptedInput.scriptLines("wait 100\ntype Today: \n  type  two \r\n# note\n\nclick 1 2  \n")
        XCTAssertEqual(lines, ["wait 100", "type Today: ", "type  two ", "click 1 2"],
                       "it used to trim every line, so \"type Today: \" typed \"Today:\"")
    }

    /// A drag with Alt holds Alt from before the button goes down until after it comes up (Slides draws off the
    /// grid that way); pdown/pmove/pup split the same drag so a script can look between the steps.
    func testADragHoldsItsModifiersAroundTheButton() {
        let alt: Int64 = 0x2_0000_0104
        let drag = ScriptedInput.pointerSteps(["drag", "10", "20", "90", "20", "alt"])
        XCTAssertEqual(drag.count, 12)
        XCTAssertEqual(drag.first, .modifier(alt, down: true))
        XCTAssertEqual(drag[1], .pointer(10, 20, .down))
        XCTAssertEqual(drag[10], .pointer(90, 20, .up))
        XCTAssertEqual(drag.last, .modifier(alt, down: false))
        XCTAssertEqual(ScriptedInput.pointerSteps(["drag", "1", "2", "3", "4"]).count, 10, "no modifiers: the plain drag")
        XCTAssertEqual(ScriptedInput.pointerSteps(["pdown", "5", "6", "alt"]), [.modifier(alt, down: true), .pointer(5, 6, .down)])
        XCTAssertEqual(ScriptedInput.pointerSteps(["pmove", "7", "8"]), [.pointer(7, 8, .move)])
        XCTAssertEqual(ScriptedInput.pointerSteps(["pup", "9", "9", "alt"]), [.pointer(9, 9, .up), .modifier(alt, down: false)])
    }
}
#endif
