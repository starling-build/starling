// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Files the system asks a Mac app to open: a double-click in Finder, Open With, a drop on the Dock icon,
// `open -a App file`. The bridge's app delegate receives them (application(_:openURLs:)) and hands the
// paths here. A launch-time request arrives while the app is still starting, so paths are held until the
// app says it is ready for them, then delivered in the order they came.

#if os(macOS)
import FlutterCocoaBridge
import Foundation

/// Paths asked for, held until a handler is there to take them.
public final class OpenFilesInbox {
    private var pending: [String] = []
    private var handler: (([String]) -> Void)?

    public init() {}

    /// Paths the system wants opened: to the handler if there is one, else kept (in order) until there is.
    public func receive(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        if let handler { handler(paths) } else { pending += paths }
    }

    /// Where paths go from now on. Anything held is delivered at once, as one batch.
    public func setHandler(_ handler: (([String]) -> Void)?) {
        self.handler = handler
        if let handler, !pending.isEmpty {
            let held = pending
            pending = []
            handler(held)
        }
    }

    /// Paths waiting for a handler.
    public var waiting: [String] { pending }
}

public enum CocoaOpenFiles {
    nonisolated(unsafe) static let inbox = OpenFilesInbox()
    nonisolated(unsafe) private static var connected = false

    /// Point the bridge at the inbox (once), so a request that comes before the app has a handler is kept.
    static func connect() {
        guard !connected else { return }
        connected = true
        flcocoa_set_open_files_handler { paths, count in
            guard let paths else { return }
            let list = (0 ..< Int(count)).compactMap { paths[$0].map { String(cString: $0) } }
            CocoaOpenFiles.inbox.receive(list)
        }
    }

    /// Files the system asks the app to open arrive here, on the main thread: the paths of one request together,
    /// and a request made while the app was starting is delivered as soon as this is set.
    public static func setHandler(_ handler: @escaping ([String]) -> Void) {
        connect()
        inbox.setHandler(handler)
    }
}
#endif
