import XCTest
import Foundation
@testable import OfficeApp

/// What the Mac app does with a file the system asks it to open (Finder double-click, Open With, Dock drop, `open -a`).
final class OpenRequestTests: XCTestCase {
    private let present: (String) -> Bool = { _ in true }

    func testEachFormatOpensInItsOwnEditor() {
        XCTAssertEqual(OpenRequest.pick(["/x/a.docx"], exists: present)?.kind, .document)
        XCTAssertEqual(OpenRequest.pick(["/x/a.RTF"], exists: present)?.kind, .document)
        XCTAssertEqual(OpenRequest.pick(["/x/a.xlsx"], exists: present)?.kind, .workbook)
        XCTAssertEqual(OpenRequest.pick(["/x/a.csv"], exists: present)?.kind, .workbook)
        XCTAssertEqual(OpenRequest.pick(["/x/a.pptx"], exists: present)?.kind, .presentation)
        XCTAssertEqual(OpenRequest.pick(["/x/a.PPT"], exists: present)?.kind, .presentation)
    }

    func testTheFirstReadableFileOfSeveralWins() {
        let r = OpenRequest.pick(["/x/photo.png", "/x/b.xlsx", "/x/c.docx"], exists: present)
        XCTAssertEqual(r?.path, "/x/b.xlsx")
        XCTAssertEqual(r?.kind, .workbook)
    }

    func testNothingOpensForAFileOfficeDoesNotRead() {
        XCTAssertNil(OpenRequest.pick(["/x/photo.png", "/x/a.odt"], exists: present))
        XCTAssertNil(OpenRequest.pick([], exists: present))
    }

    func testAFileThatHasGoneIsSkipped() {
        let r = OpenRequest.pick(["/x/gone.docx", "/x/here.pptx"], exists: { $0 == "/x/here.pptx" })
        XCTAssertEqual(r?.path, "/x/here.pptx")
    }

    /// The Info.plist's document types come from build/macos-doc-types.txt: a type declared there that the app would not
    /// open (or one it opens that Finder never offers it) is a bug in one of the two lists.
    func testDeclaredDocumentTypesAreExactlyWhatIsOpened() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let list = try String(contentsOf: repo.appendingPathComponent("build/macos-doc-types.txt"), encoding: .utf8)
        var declared = Set<String>()
        for line in list.split(separator: "\n") where !line.hasPrefix("#") && !line.isEmpty {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false)
            XCTAssertEqual(parts.count, 3, "name|extensions|UTIs: \(line)")
            guard parts.count == 3 else { continue }
            declared.formUnion(parts[1].split(separator: " ").map(String.init))
        }
        XCTAssertEqual(declared, Set(OpenRequest.extensions))
    }
}
