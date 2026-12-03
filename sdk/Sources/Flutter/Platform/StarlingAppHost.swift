// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Foundation

// The host-neutral app entry: the same widget tree runs as a Starling
// desktop child (DMA-BUF compositing, chosen when the shell's socket is in
// the environment) or in an ordinary window (GTK, for standalone dev runs).
// The windowed side stays out of this module — FlutterShared must not drag
// GTK into every desktop app — so it arrives through hooks that
// FlutterGTK's GTKWindowedHost.install() fills in when linked.

/// Boots a window and runs the tree; never returns. Installed by
/// GTKWindowedHost.install() (FlutterGTK). (title, width, height, root).
///
/// `root` escapes. Two of the four hosts build the tree inside the call, but
/// the UIKit one cannot: UIApplicationMain owns the launch sequence, so the
/// engine — and therefore the earliest moment a tree may be mounted — exists
/// only inside a delegate callback that runs after this closure would
/// otherwise have returned. Marking it here rather than having that one host
/// copy the builder into a box keeps the escape visible at the declaration.
public nonisolated(unsafe) var windowedHostBoot:
    ((String, Int, Int, @escaping () -> Widget) -> Void)? = nil

/// Installs a repeating timer on whatever loop the host runs the UI on;
/// returns a token keeping it alive (or nil for hosts that retain it
/// themselves). Installed alongside windowedHostBoot: GCD's main queue is
/// pumped on the DMA-BUF child host but NOT under a GTK main loop, which
/// is why hosts get a say. (seconds, tick).
public nonisolated(unsafe) var hostPeriodicTimerInstall:
    ((Double, @escaping () -> Void) -> AnyObject?)? = nil

/// Asks the host's EMBEDDER for a real engine frame -- the begin-frame /
/// draw-frame pass, through the engine's own scheduler. Installed by hosts
/// where the bridge's programmatic `scheduleFrame` never produces one: on
/// Win32, `PlatformDispatcher.scheduleFrame` reaches
/// `Engine::ScheduleFrame` through the Swift-bridge registry and no frame
/// ever comes back, while the embedder-API path this hook takes
/// (`ForceRedraw` -> `FlutterEngineScheduleFrame`, the same call a resize
/// makes) reliably does. Without it, a `setState` from a
/// `DispatchQueue.main.async` callback -- a shell menu's verbs arriving,
/// a listing finishing its load -- composites only when the next
/// input-driven frame happens along, measured at ~630ms of nothing under
/// a motionless pointer.
public nonisolated(unsafe) var hostScheduleEngineFrame: (() -> Void)? = nil

/// Retitles the host window — a document app showing "report.rtf •".
/// Installed by the windowed hosts that own a window; nil under the
/// Starling shell, which titles a child's window from the registry (a
/// title channel over the DMA-BUF socket is the plan's Phase 3 item).
public nonisolated(unsafe) var hostSetWindowTitle: ((String) -> Void)? = nil

/// Tells a web page the app is in its compact reading chrome, so the page's
/// own header can step aside; nil on every host with no page around the app.
public nonisolated(unsafe) var hostSetPageReading: ((Bool) -> Void)? = nil

/// How much of the canvas's top (edge 0) or bottom (edge 1) the page's own header or footer covers, in points. A
/// web page that keeps its canvas one size (resizing it redraws everything, which a slow phone shows as a flash)
/// lays its header over the canvas, and the app leaves that room; nil, and 0 for a page that does not, mean none.
public nonisolated(unsafe) var hostPageInset: ((Int) -> Double)? = nil

/// The window's application id: its Wayland app_id and X11 WM_CLASS, which
/// a desktop matches to the `.desktop` entry (its file name, or its
/// `StartupWMClass`) to pick the dock icon. The APP sets it before
/// runStarlingApp; a host that owns a window gives the window this id.
/// nil keeps the toolkit's default (the executable's name).
public nonisolated(unsafe) var hostWindowAppId: String? = nil

/// Changes the window's application id after it is shown — one window
/// switching from one of an app's entries to another (Writer to Sheets).
/// Installed by the windowed hosts that can; nil elsewhere.
public nonisolated(unsafe) var hostSetWindowAppId: ((String) -> Void)? = nil

/// Asked when the user closes the host window — its X, Alt+F4. The APP
/// installs it: false keeps the window open, for a document with unsaved
/// changes while the app asks about them. Hosts that can intercept a close
/// (Win32) consult it; under the others a close is not asked about.
public nonisolated(unsafe) var appShouldCloseWindow: (() -> Bool)? = nil

/// Closes the host window for real, without asking `appShouldCloseWindow`
/// — what the app calls once the question is answered. Installed by hosts
/// that consult the hook above; nil elsewhere.
public nonisolated(unsafe) var hostCloseWindow: (() -> Void)? = nil

/// Puts the host window into full screen (true) or back (false) — a slide
/// show. Installed by hosts whose window can (Cocoa); nil elsewhere, and
/// the app shows its full-screen content inside the window instead.
public nonisolated(unsafe) var hostSetFullscreen: ((Bool) -> Void)? = nil

/// A debugging query the host can put to the app — the browser page's
/// `starling.debug(kind)` — answered with text, or nil for a kind the app
/// does not know. The app installs it; hosts with no such door leave it.
public nonisolated(unsafe) var hostDebugQuery: ((String) -> String?)? = nil

/// The page is going out of sight (its tab hidden, or the tab closing): what
/// an app would write a moment later it writes now, since a closing page may
/// never get that moment. Only the browser calls it.
public nonisolated(unsafe) var hostPageHidden: (() -> Void)? = nil

/// Opens a URL in whatever the platform uses for it — the browser, the
/// mail client. Installed by the windowed hosts; nil where nothing can.
public nonisolated(unsafe) var hostOpenURL: ((String) -> Void)? = nil

/// Prints a PDF file through the platform's print dialog. Installed by
/// hosts that have one (Cocoa via PDFKit); nil elsewhere, and the app
/// falls back to handing the PDF over.
public nonisolated(unsafe) var hostPrintPDF: ((String) -> Void)? = nil

/// Prints a PDF given as bytes (and the document's name): the browser,
/// which has no files, prints this way. Apps render the same PDF as for
/// `hostPrintPDF` and hand it over without writing a file.
public nonisolated(unsafe) var hostPrintPDFBytes: ((Data, String) -> Void)? = nil

/// Whether this host can print at all, by file or by bytes.
public var hostCanPrintPDF: Bool { hostPrintPDF != nil || hostPrintPDFBytes != nil }

/// The main entry point for an app that should run under whichever host is
/// available:
/// - `FLUTTER_DMABUF_SOCKET` set (spawned by the Starling shell) — the GPU
///   DMA-BUF child path, exactly `runApp`.
/// - Otherwise, an installed windowed host (GTK — link FlutterGTK and call
///   `GTKWindowedHost.install()` before this).
/// Neither: fail loudly, with the fix in the message.
public func runStarlingApp(title: String, width: Int = 800, height: Int = 600,
                           root: @escaping () -> Widget) {
    #if os(Linux)
    if let sock = ProcessInfo.processInfo.environment["FLUTTER_DMABUF_SOCKET"],
       !sock.isEmpty {
        runApp(root())
        return
    }
    #endif
    if let boot = windowedHostBoot {
        boot(title, width, height, root)
        return
    }
    fatalError("""
    [runStarlingApp] no host: not spawned by the Starling shell \
    (FLUTTER_DMABUF_SOCKET unset) and no windowed host installed — link \
    FlutterGTK and call GTKWindowedHost.install() for standalone windows.
    """)
}

/// A repeating tick on the UI thread, host-appropriate: g_timeout under a
/// GTK main loop, a main-queue DispatchSourceTimer on the child host. Keep
/// the returned token alive for as long as the tick should fire (app-scope
/// tickers can discard it — hosts retain what they must).
/// Token holder — DispatchSourceTimer is a protocol, and the API promises
/// a class instance the caller can retain.
#if os(WASI)
// No Dispatch sources here; the Timer stand-in (Foundation/WebSupport.swift)
// repeats on the page's event loop.
@discardableResult
public func startPeriodicTimer(seconds: Double,
                               _ tick: @escaping () -> Void) -> AnyObject? {
    if let install = hostPeriodicTimerInstall {
        return install(seconds, tick)
    }
    return Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { _ in tick() }
}

public func stopPeriodicTimer(_ token: AnyObject?) {
    (token as? Timer)?.invalidate()
}
#else
fileprivate final class _TimerToken {
    let timer: any DispatchSourceTimer
    init(_ timer: any DispatchSourceTimer) { self.timer = timer }
    deinit { timer.cancel() }
}

@discardableResult
public func startPeriodicTimer(seconds: Double,
                               _ tick: @escaping () -> Void) -> AnyObject? {
    if let install = hostPeriodicTimerInstall {
        return install(seconds, tick)
    }
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: .now() + seconds, repeating: seconds)
    timer.setEventHandler(handler: tick)
    timer.resume()
    // App-scope tickers discard the token; keep the source alive anyway.
    let token = _TimerToken(timer)
    _liveTimers.append(token)
    return token
}

/// Stop a ticker from `startPeriodicTimer`.
///
/// A surface that only means something while it is on screen should stop
/// ticking when it is not. That is not a micro-optimisation on Starling's
/// parked overlays: they keep their window AND their widget tree so a show is
/// instant, so a tick that calls `setState` while parked is a full build,
/// layout and paint of a tree nobody can see, for as long as the process
/// lives.
public func stopPeriodicTimer(_ token: AnyObject?) {
    if let source = token as? (any DispatchSourceTimer) {
        source.cancel()
        return
    }
    if let held = token as? _TimerToken {
        held.timer.cancel()
        _liveTimers.removeAll { $0 === held }
    }
}

private nonisolated(unsafe) var _liveTimers: [AnyObject] = []
#endif
