#if !os(WASI)
import XCTest
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Flutter
import FlutterSwiftBridge
@testable import OfficeApp
@testable import OfficeText

/// The C `connect`, outside the test class (whose own `connect(_:)` would shadow it).
private func systemConnect(_ fd: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 { connect(fd, address, length) }

/// W-AGENT-4 phase (c): an outside agent drives the open Writer window through a local socket that is off until the
/// user switches it on, and the status bar says while one is connected.
final class AgentSocketTests: XCTestCase {
    private func settle(_ ui: WidgetTester, _ secs: Double = 0.05) { for _ in 0 ..< 3 { ui.pump(); RunLoop.main.run(until: Date().addingTimeInterval(secs)) } }

    private func connect(_ path: String) -> Int32 {
        let fd = socket(AF_UNIX, agentStreamSocketType, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in path.utf8.enumerated() { raw[i] = b }
        }
        let r = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { systemConnect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        return r == 0 ? fd : -1
    }

    /// Sends one request line and waits (the main thread keeps running, as the app's does) for the reply line.
    private func ask(_ fd: Int32, _ line: String, _ ui: WidgetTester) -> String {
        var reply: String? = nil
        DispatchQueue.global().async {
            let out = Array((line + "\n").utf8)
            _ = write(fd, out, out.count)
            var data = [UInt8]()
            var b: UInt8 = 0
            while read(fd, &b, 1) == 1, b != 0x0A { data.append(b) }
            let s = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { reply = s }
        }
        let until = Date().addingTimeInterval(10)
        while reply == nil, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        return reply ?? ""
    }

    func testAnAgentDrivesTheOpenWindowThroughAnOptInLocalSocket() throws {
        let ui = WidgetTester(FluentApp(theme: OfficeAppearance.theme(.light), home: OfficeShell(initialPath: nil, startBlank: true), title: "t"),
                              size: Size(1280, 800))
        defer { ui.dispose() }
        let shell = try XCTUnwrap(ui.state(OfficeShellState.self))
        let c = shell.session.controller
        XCTAssertNil(shell.agentSocketPath, "nothing listens until the user switches it on")
        XCTAssertFalse(ui.has(text: "Agent: listening"))
        XCTAssertTrue(ui.tap(tip: "Let an agent control this window")); settle(ui)
        let path = try XCTUnwrap(shell.agentSocketPath, "the switch starts the endpoint")
        defer { if shell.agentSocketPath != nil { shell._toggleAgent() } }
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600, "only this user can connect")
        XCTAssertTrue(ui.has(text: "Agent: listening"))

        let fd = connect(path)
        XCTAssertGreaterThanOrEqual(fd, 0)
        settle(ui)
        XCTAssertTrue(ui.has(text: "Agent connected"), "the status bar says an agent is attached")
        let reply = ask(fd, #"{"id":1,"op":"text","text":"Hello from the agent"}"#, ui)
        XCTAssertTrue(reply.contains("\"ok\":true"), reply)
        XCTAssertTrue(c.document.paragraphs.contains { $0.text.contains("Hello from the agent") }, "the window's own document changed")
        c.undo(); settle(ui)
        XCTAssertFalse(c.document.paragraphs.contains { $0.text.contains("Hello from the agent") }, "and it is one undo for the user")

        close(fd); settle(ui, 0.2)
        XCTAssertTrue(ui.has(text: "Agent: listening"), "the indicator drops when the agent leaves")
        XCTAssertTrue(ui.tap(tip: "Stop letting an agent control this window")); settle(ui)
        XCTAssertNil(shell.agentSocketPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "the socket file is gone")
        XCTAssertFalse(ui.has(text: "Agent: listening"))
    }
}
#endif
