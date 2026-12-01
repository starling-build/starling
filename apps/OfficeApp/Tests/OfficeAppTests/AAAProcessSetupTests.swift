import XCTest
@testable import OfficeApp

/// Runs first (XCTest takes the classes in name order). The bridge's ICU can be given its data only before the first paragraph of the
/// process is built; on the Mac a suite that lays text out first leaves it empty for the whole run, and every test that depends on word
/// wrapping (SheetSideLegendTests) then fails or not by the order it runs in.
final class AAAProcessSetupTests: XCTestCase {
    override class func setUp() { initializeHeadlessText() }
    func testTheProcessIsSetUp() {}
}
