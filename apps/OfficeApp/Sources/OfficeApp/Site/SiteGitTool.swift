// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Where Sites find git. On macOS and Linux they run "/usr/bin/env git",
// which searches PATH. Windows has no /usr/bin/env, so there the app looks
// for git.exe itself, on PATH first and then where the Git for Windows
// installer puts it, and runs that file directly. Without one, every Sites
// error says to install Git for Windows (SiteError), instead of Foundation's
// "file not found" for /usr/bin/env.
//
// The search is plain string work on an environment and a file check that
// are passed in, so the unit tests run it on Linux too (debug builds).

#if !os(WASI)
import Flutter
import Foundation

enum SiteGitTool {
    #if os(Windows) || DEBUG
    static let missingOnWindows = "Git was not found. Install Git for Windows (https://git-scm.com/download/win), then try again."

    /// Where git.exe may be, in order: each PATH folder, then the folders the
    /// Git for Windows installer uses (for everyone, 32-bit, or one user).
    /// Windows variable names ignore case ("Path" and "PATH" are the same).
    static func windowsCandidates(environment: [String: String]) -> [String] {
        func value(_ name: String) -> String? {
            let wanted = name.uppercased()
            return environment.keys.sorted().first { $0.uppercased() == wanted }.flatMap { environment[$0] }
        }
        func folder(_ text: Substring) -> String? {
            var dir = String(text.filter { $0 != "\"" }).trimmingWhitespace()
            while dir.hasSuffix("\\") || dir.hasSuffix("/") { dir.removeLast() }
            return dir.isEmpty ? nil : dir
        }
        var out: [String] = []
        func add(_ path: String) {
            let key = path.lowercased()
            if !out.contains(where: { $0.lowercased() == key }) { out.append(path) }
        }
        for entry in (value("PATH") ?? "").split(separator: ";") {
            if let dir = folder(entry) { add(dir + "\\git.exe") }
        }
        let roots: [(String, String)] = [
            ("ProgramFiles", "Git"), ("ProgramW6432", "Git"), ("ProgramFiles(x86)", "Git"),
            ("LocalAppData", "Programs\\Git"),
        ]
        for (variable, sub) in roots {
            guard let text = value(variable), let root = folder(Substring(text)) else { continue }
            add(root + "\\" + sub + "\\cmd\\git.exe")
            add(root + "\\" + sub + "\\bin\\git.exe")
        }
        add("C:\\Program Files\\Git\\cmd\\git.exe")
        return out
    }

    /// The first candidate that is a file, or nil when git is not installed.
    static func findOnWindows(environment: [String: String], isFile: (String) -> Bool) -> String? {
        windowsCandidates(environment: environment).first(where: isFile)
    }

    static func windowsGit() -> String? {
        findOnWindows(environment: ProcessInfo.processInfo.environment) { path in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
    }
    #endif
}

#if os(Windows) || DEBUG
extension SiteGitUpload {
    /// The upload on Windows (no posix_spawn): Foundation's Process. Output
    /// is read on its own thread so a full pipe cannot stall git, kept to the
    /// last 64 KB, and not waited for past a second once git has ended (a
    /// helper may still hold the pipe). Stop and the deadline end git itself;
    /// its transport child ends when git's pipe to it closes.
    static func runWithProcess(arguments: [String], environment: [String: String], timeout: TimeInterval,
                               control: SitePublishControl) -> Result {
        guard !arguments.isEmpty else { return Result(status: 127, output: "Could not start the upload process.", stopped: nil) }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return Result(status: 127, output: "Could not start the upload process.", stopped: nil) }
        let lock = NSLock(), finished = DispatchSemaphore(value: 0)
        var output = Data()
        let reader = pipe.fileHandleForReading
        Thread.detachNewThread {
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                lock.lock()
                output.append(chunk)
                if output.count > 65_536 { output.removeFirst(output.count - 65_536) }
                lock.unlock()
            }
            finished.signal()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var stopped: StopReason?
        while process.isRunning {
            if control.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline {
                stopped = control.isCancelled ? .cancelled : .timedOut
                process.terminate()
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        _ = finished.wait(timeout: .now() + 1)
        lock.lock()
        let text = String(decoding: output, as: UTF8.self)
        lock.unlock()
        if let stopped { return Result(status: -1, output: text, stopped: stopped) }
        return Result(status: process.terminationStatus, output: text, stopped: nil)
    }
}
#endif

#endif
