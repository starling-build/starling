import XCTest
import Foundation
import OfficeText
@testable import OfficeApp

/// Off by default. RESAVE_OUT=dir RESAVE_IN=dir[:dir...] opens every .docx under the input folders as the app does and
/// saves it again, writing each saved package's parts (name, then bytes; no zip dates) to dir/<file>.parts. Run it on
/// two builds and compare the folders to show a writer change leaves every saved file as it was.
final class ResaveDumpTests: XCTestCase {
    func testResaveEveryDocument() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["RESAVE_OUT"], let ins = env["RESAVE_IN"] else { throw XCTSkip("RESAVE_OUT and RESAVE_IN run it") }
        let fm = FileManager.default
        try fm.createDirectory(atPath: out, withIntermediateDirectories: true)
        var files: [String] = []
        for dir in ins.split(separator: ":").map(String.init) {
            for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".docx") { files.append(dir + "/" + f) }
        }
        for path in files.sorted() {
            var dump = Data()
            do {
                let opened = try OfficeFormats.read(path)
                let data = try BigStack.run { try DocxFormat.write(opened.document, pageSetup: opened.pageSetup ?? .letter) }
                for e in try Zip.read(data) {
                    dump.append(Data("== \(e.name) \(e.data.count)\n".utf8)); dump.append(e.data); dump.append(Data("\n".utf8))
                }
            } catch {
                dump = Data("error \(error)\n".utf8)
            }
            fm.createFile(atPath: out + "/" + (path as NSString).lastPathComponent + ".parts", contents: dump)
        }
    }
}
