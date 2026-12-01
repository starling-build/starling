#if !os(WASI)
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// `SOCK_STREAM` as `socket(2)` takes it: glibc imports it as an enum (`__socket_type`), Darwin as a plain Int32.
let agentStreamSocketType: Int32 = {
    #if os(Linux)
    return Int32(SOCK_STREAM.rawValue)
    #else
    return SOCK_STREAM
    #endif
}()

/// The agent endpoint of the running window (W-AGENT-4 phase c, docs/plans/writer-agent-api.md section 10): a Unix
/// domain socket, mode 0600 so only this user can connect, carrying the `--agent` protocol (one JSON object per line
/// in, one per line out). Reading happens on background threads; every request runs `handler` on the main thread, one
/// at a time, so an op never races the UI. `onClients` hears the number of connected clients, on the main thread.
final class AgentSocketServer {
    let path: String
    private let handler: (String) -> String
    var onClients: ((Int) -> Void)?
    private var listenFD: Int32 = -1
    private let lock = NSLock()
    private var clients: Set<Int32> = []
    private var stopped = false

    struct Failure: Error { let message: String }

    /// Where an endpoint for this process listens.
    static func defaultPath() -> String {
        let dir = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"].flatMap { $0.isEmpty ? nil : $0 } ?? NSTemporaryDirectory()
        return (dir as NSString).appendingPathComponent("starling-office-agent-\(getpid()).sock")
    }

    init(path: String = AgentSocketServer.defaultPath(), handler: @escaping (String) -> String) {
        self.path = path
        self.handler = handler
    }

    func start() throws {
        let fd = socket(AF_UNIX, agentStreamSocketType, 0)
        guard fd >= 0 else { throw Failure(message: "no socket: \(String(cString: strerror(errno)))") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { close(fd); throw Failure(message: "the socket path is too long") }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        unlink(path)
        // Created owner-only from the start, not narrowed afterwards.
        let old = umask(0o177)
        let bound = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, listen(fd, 8) == 0 else {
            let why = String(cString: strerror(errno))
            close(fd); unlink(path)
            throw Failure(message: "cannot listen on \(path): \(why)")
        }
        chmod(path, 0o600)
        listenFD = fd
        Thread.detachNewThread { [weak self] in self?.acceptLoop(fd) }
    }

    /// Stops listening and drops every client; the socket file goes.
    func stop() {
        lock.lock()
        stopped = true
        let fd = listenFD
        listenFD = -1
        for c in clients { shutdown(c, Int32(SHUT_RDWR)) }
        lock.unlock()
        if fd >= 0 { shutdown(fd, Int32(SHUT_RDWR)); close(fd) }
        unlink(path)
    }

    deinit { stop() }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let c = accept(fd, nil, nil)
            lock.lock()
            let done = stopped
            if c >= 0, !done { clients.insert(c) }
            lock.unlock()
            if c < 0 || done { if c >= 0 { close(c) }; return }
            announce()
            Thread.detachNewThread { [weak self] in self?.serve(c) }
        }
    }

    private func announce() {
        lock.lock(); let n = clients.count; lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onClients?(n) }
    }

    private func serve(_ c: Int32) {
        var pending = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        reading: while true {
            let n = read(c, &chunk, chunk.count)
            if n <= 0 { break }
            pending.append(contentsOf: chunk[0 ..< n])
            while let nl = pending.firstIndex(of: 0x0A) {
                let line = String(decoding: pending[pending.startIndex ..< nl], as: UTF8.self)
                pending.removeSubrange(pending.startIndex ... nl)
                if line.allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\r" }) { continue }
                var reply = ""
                DispatchQueue.main.sync { reply = self.handler(line) }
                let out = Array((reply + "\n").utf8)
                var sent = 0
                while sent < out.count {
                    let w = write(c, Array(out[sent...]), out.count - sent)
                    if w <= 0 { break reading }
                    sent += w
                }
            }
        }
        lock.lock(); clients.remove(c); lock.unlock()
        close(c)
        announce()
    }
}
#endif
