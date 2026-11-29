import XCTest
@testable import OfficeText

/// The faces Word sets unkerned (MS Mincho, MS Gothic, their P faces, Kyokasho-tai) and Yu Mincho are told by name,
/// remembered per name: the answer must not change on the second ask, nor leak from one name to another.
final class KernFaceMemoTests: XCTestCase {
    func testKernFacesAreToldByNameTheSameOnEveryAsk() {
        for _ in 0..<2 {
            XCTAssertTrue(familyIsMSJapanese("MS Mincho"))
            XCTAssertTrue(familyIsMSJapanese("ＭＳ Ｐゴシック"))
            XCTAssertTrue(familyIsMSJapanese("HGKyokashotai"))
            XCTAssertFalse(familyIsMSJapanese("Yu Mincho"))
            XCTAssertFalse(familyIsMSJapanese("Times New Roman"))
            XCTAssertTrue(familyIsYuMincho("Yu Mincho Demibold"))
            XCTAssertTrue(familyIsYuMincho("游明朝"))
            XCTAssertFalse(familyIsYuMincho("MS Mincho"))
            XCTAssertFalse(familyIsYuMincho("Yu Gothic"))
        }
    }
}
