// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import PackageDescription
import Foundation

// --- Platform-conditional paths -----------------------------------------------

// Absolute path to this package's directory. engineOutDir is derived from it so
// that -L / -rpath flags resolve correctly even when this package is consumed as
// a dependency: the executable link step runs in the *consumer's* directory (e.g.
// apps/FlutterDemoApp), where a relative "../engine/..." would point at the wrong
// place. Using #filePath makes the path independent of the build invocation's cwd.
let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

// Overridable by environment, because where the engine was built or unpacked is
// not a property of the package. The default is the layout this repo has always
// used, so an in-tree build still takes no configuration.
// Context.environment, not ProcessInfo: it is the API SwiftPM sanctions for
// manifests and the one it tracks for cache invalidation, so changing the
// variable actually re-evaluates the manifest. swift-corelibs-foundation reads
// CURL_LIBRARY_PATH and friends the same way.
func env(_ key: String, default fallback: String) -> String {
    guard let v = Context.environment[key], !v.isEmpty else { return fallback }
    return v
}

// No toolchain include path here any more: <swift/bridging>, the only toolchain
// header the bridge headers needed, is vendored by tools/sync-vendored-headers.sh
// and resolves through the C++ target's own include/ directory. That removed an
// absolute -I from every Swift target in the package.

// Where the engine binaries are, in precedence order:
//
//   1. $FLUTTER_SWIFT_ENGINE_OUT      — explicit override, wins always
//   2. <package>/engine/lib           — a distribution bundle (tools/make-bundle.sh);
//                                       this is what an external consumer gets
//   3. a sibling engine checkout      — developing on the engine and the framework
//                                       together, either through an `engine`
//                                       symlink beside this package or a sibling
//                                       clone of starling-engine
//
// Probing for (2) is what lets one tarball carry the framework and the engine
// together: a consumer unpacks it, depends on it by path, and needs no engine
// checkout and no configuration. Note this keeps -L/-rpath as .unsafeFlags, which
// is legal for a path dependency and is the reason the bundle is distributed as a
// directory to point at rather than a versioned SwiftPM dependency.
//
// The candidate is identified by a *file* that must exist in it, not by the
// directory: an engine out/ directory is created by `gn gen` long before anything
// is built, so testing the directory alone happily selects an empty one and the
// link fails with an unresolved -lflutter_engine instead of falling through.
func dirContaining(_ candidates: [(dir: String, marker: String)]) -> String? {
    candidates.first { FileManager.default.fileExists(atPath: $0.dir + "/" + $0.marker) }?.dir
}

// --- iOS ---------------------------------------------------------------------
//
// An environment variable rather than `#if os(iOS)`, and it has to be: a
// manifest is compiled and run on the HOST, so when SwiftPM cross-compiles this
// package for iOS (`--triple arm64-apple-ios…-simulator`) every `#if` here
// still reports macOS. There is no target-platform predicate available to a
// manifest at all — Context exposes none — so the iOS build is an explicit
// opt-in, the same shape as the desktop apps' STARLING_APP_GTK.
//
//   STARLING_IOS=1        the simulator (the default: it needs no signing
//                         identity, so it is the one that can be driven
//                         unattended)
//   STARLING_IOS=device   a real iPhone
//
// It selects the engine out-directory and swaps the Cocoa host for the UIKit
// one. Both must move together — Flutter.framework and FlutterMacOS.framework
// are different frameworks with different view controllers — which is why one
// variable drives both rather than the targets each probing for themselves.
let iosMode = env("STARLING_IOS", default: "")
let iosBuild = !iosMode.isEmpty
let iosDevice = iosMode == "device"

// Canonicalise before this reaches a -L or an -rpath. The candidates above are
// built with "..", and this package is often reached through a symlink (the
// desktop points its repo-root `sdk` at a checkout of this repo). Clang
// normalises -L paths *lexically*: it rewrites `<repo>/sdk/../starling-engine`
// to `<repo>/starling-engine`, which is a different directory whenever `sdk` is
// a symlink pointing outside `<repo>` — and it is. The kernel resolves the
// original correctly, ld resolves it correctly, and `ls` shows the library
// sitting there, so the failure reads as an impossible
// "cannot find -lflutter_engine" against a -L you can see is right.
//
// resolvingSymlinksInPath(), not .standardized: standardized does the same
// lexical collapse clang does and reproduces the bug exactly.
func canonical(_ path: String) -> String {
    let url = URL(fileURLWithPath: path)
    guard FileManager.default.fileExists(atPath: path) else { return url.path }
    return url.resolvingSymlinksInPath().path
}

#if os(Linux)
// On Linux the Swift bridge is merged into libflutter_engine.so.
let engineLinkName = "flutter_engine"
let engineMarker = "libflutter_engine.so"
let engineCandidates = [
    packageDir + "/engine/lib",
    packageDir + "/../engine/src/out/host_debug",
    packageDir + "/../starling-engine/engine/src/out/host_debug",
]
#elseif os(Windows)
// On Windows the Swift bridge is merged into flutter_engine.dll, exactly as on
// Linux; what gets linked is that DLL's import library. GN names it after the
// DLL — flutter_engine.dll.lib — and clang's -l appends the .lib, so the link
// name has to carry the .dll.
let engineLinkName = "flutter_engine.dll"
let engineMarker = "flutter_engine.dll.lib"
let engineCandidates = [
    packageDir + "/engine/lib",
    packageDir + "/../engine/src/out/host_debug",
    packageDir + "/../starling-engine/engine/src/out/host_debug",
]
#else
// On macOS the Swift bridge is a separate libswift_bridge.dylib that sits
// alongside FlutterMacOS.framework (the engine itself) in engineOutDir —
// the framework is a Mach-O of its own, so there is nothing to merge it into
// the way Linux and Windows merge it into flutter_engine.
// Two out-directory spellings, because flutter/tools/gn names the mac output
// after the CPU only when it is not the default: an Apple Silicon build
// (--mac-cpu arm64) lands in host_debug_arm64, an Intel one in host_debug.
// Listing both keeps the in-tree default working on either machine.
//
// iOS builds on the same host and links the same libswift_bridge.dylib, so
// only the out-directory changes: flutter/tools/gn names it after the target
// and the CPU, and a simulator build is not interchangeable with a device one
// (different SDK, different architecture slice), so the two are separate
// directories rather than one probed pair.
let engineLinkName = "swift_bridge"
let engineMarker = "libswift_bridge.dylib"
let engineDirNames: [String] = iosBuild
    ? (iosDevice ? ["ios_debug_arm64"] : ["ios_debug_sim_arm64"])
    : ["host_debug_arm64", "host_debug"]
let engineCandidates = [packageDir + "/engine/lib"]
    + engineDirNames.flatMap {
        [packageDir + "/../engine/src/out/" + $0,
         packageDir + "/../starling-engine/engine/src/out/" + $0]
    }
#endif

// nil when no engine is present locally — which flips the package into
// static mode (below) instead of pointing -L at a directory that isn't there.
let engineDirFound: String? = {
    if let v = Context.environment["FLUTTER_SWIFT_ENGINE_OUT"], !v.isEmpty { return v }
    return dirContaining(engineCandidates.map { ($0, engineMarker) })
}()

let engineOutDir = canonical(engineDirFound ?? engineCandidates[0])

// --- Linkage mode --------------------------------------------------------------
//
// dynamic — an engine checkout or bundle is present: link its .so with
//           -L/-rpath. Those are .unsafeFlags, so this mode is for path
//           consumption (in-tree development, the make-bundle.sh SDK).
// static  — no local engine: the engine arrives as a SwiftPM binaryTarget
//           (SE-0482 staticLibrary artifactbundle, tools/make-static-engine.sh)
//           and the manifest carries no unsafe linker flags at all, which is
//           what makes versioned `.package(url:from:)` consumption legal.
//           System libraries the archive expects become plain .linkedLibrary.
//
// The mode is chosen by whether an engine was found; FLUTTER_SWIFT_LINK=static
// or =dynamic overrides. On Ubuntu 26.04 the glibc math compat flags (below)
// are still unsafe and unavoidable, so versioned consumption works on other
// platforms first — see README.
#if os(Linux)
let linkModeOverride = env("FLUTTER_SWIFT_LINK", default: "")
let staticEngine = linkModeOverride == "static"
    || (linkModeOverride != "dynamic" && engineDirFound == nil)
#else
let staticEngine = false
#endif

// Where the static artifactbundle comes from: a locally built one wins (its
// checksum changes on every rebuild, so pre-release verification cannot go
// through the published URL), otherwise the released artifact.
let staticBundleLocal: String? = {
    guard staticEngine else { return nil }
    if let v = Context.environment["FLUTTER_SWIFT_ENGINE_BUNDLE"], !v.isEmpty { return v }
    let inTree = packageDir + "/.build/static-engine/FlutterEngineStatic.artifactbundle"
    return FileManager.default.fileExists(atPath: inTree + "/info.json")
        ? ".build/static-engine/FlutterEngineStatic.artifactbundle" : nil
}()
let staticBundleURL =
    "https://github.com/starling-build/starling-sdk/releases/download/v0.1.0/FlutterEngineStatic.artifactbundle.zip"
let staticBundleChecksum =
    "acc453fd93119e9d1ddd6aa1a9fcf63b545c7f8b8ae9adfee5458d7f695d4646"

// The engine .so link flags for dynamic mode; empty in static mode, where the
// binaryTarget supplies the objects and these system libraries — dynamic
// dependencies of the engine core — are declared safely instead.
let engineLinkSettings: [LinkerSetting]
let staticSystemLibs: [LinkerSetting]
#if os(Linux)
if staticEngine {
    engineLinkSettings = []
    staticSystemLibs = [
        .linkedLibrary("drm"),
        .linkedLibrary("gbm"),
        .linkedLibrary("EGL"),
        .linkedLibrary("GLESv2"),
        .linkedLibrary("input"),
        .linkedLibrary("udev"),
        .linkedLibrary("xkbcommon"),
    ]
} else {
    engineLinkSettings = [
        .unsafeFlags([
            "-L\(engineOutDir)", "-l\(engineLinkName)",
            "-Xlinker", "-rpath", "-Xlinker", "\(engineOutDir)",
        ]),
    ]
    staticSystemLibs = []
}
#elseif os(Windows)
// No rpath on Windows — the loader has no such concept. flutter_engine.dll is
// found beside the .exe (or on PATH), which is what staging arranges; the link
// step only needs the import library.
engineLinkSettings = [
    .unsafeFlags(["-L\(engineOutDir)", "-l\(engineLinkName)"]),
]
staticSystemLibs = []
#else
engineLinkSettings = [
    .unsafeFlags([
        "-L\(engineOutDir)", "-l\(engineLinkName)",
        "-Xlinker", "-rpath", "-Xlinker", "\(engineOutDir)",
    ]),
]
staticSystemLibs = []
#endif

// The 6.2.4 toolchain is an ubuntu24.04 build, and Ubuntu 26.04 — the base
// platform — pairs glibc 2.43 with libstdc++ 15. That combination makes the
// C++-interop importer parse <cmath> textually *and* from the prebuilt `std`
// module, so Foundation's C shim dies with "cmath: redefinition of 'acos'".
// Predefining libstdc++'s <math.h> include guard stops the textual pull;
// force-including glibc's math.h keeps the C declarations every TU expects.
// Identical semantics on older glibc, so it used to be applied uniformly rather
// than version-gated. Remove once the toolchain ships a native 26.04 build.
// Full write-up: docs/BUILDING.md.
//
// Applying it uniformly turned out to cost more than it looked. These are the
// last .unsafeFlags on every Swift target, and .unsafeFlags anywhere in a package
// makes the *whole* package unusable as a versioned dependency (SwiftPM rejects
// it before compiling). So they are now added only where the clash exists, which
// leaves macOS and pre-26.04 Linux consumers with a publishable package and makes
// this self-healing once the toolchain is fixed.
//
// libstdc++ 15 is the discriminator: 24.04 ships 13/14, 26.04 ships 15. That is a
// heuristic for a known-bad pairing, not a feature test — a compile probe would be
// exact but manifests are evaluated constantly and must stay cheap. Override with
// FLUTTER_SWIFT_GLIBC_MATH_COMPAT=1 or =0 when it guesses wrong.
func needsGlibcMathCompat() -> Bool {
    if let forced = ProcessInfo.processInfo.environment["FLUTTER_SWIFT_GLIBC_MATH_COMPAT"],
       !forced.isEmpty {
        return forced != "0"
    }
    let fm = FileManager.default
    guard fm.fileExists(atPath: "/usr/include/math.h") else { return false }
    let newest = ((try? fm.contentsOfDirectory(atPath: "/usr/include/c++")) ?? [])
        .compactMap { Int($0) }.max() ?? 0
    return newest >= 15
}

#if os(Linux)
let glibcMathCompat = needsGlibcMathCompat()
    ? ["-Xcc", "-D_GLIBCXX_MATH_H", "-Xcc", "-include", "-Xcc", "/usr/include/math.h"]
    : []
#else
let glibcMathCompat: [String] = []
#endif

// C++ interop plus, only where it is actually needed, the glibc compat flags.
// Built as a list so that when the compat flags are empty no .unsafeFlags setting
// is emitted at all — an empty one would still taint the package.
let cxxInteropSettings: [SwiftSetting] = glibcMathCompat.isEmpty
    ? [.interoperabilityMode(.Cxx)]
    : [.interoperabilityMode(.Cxx), .unsafeFlags(glibcMathCompat)]

// Bridge headers are vendored under Sources/FlutterSwiftBridgeCxx/include/engine
// (tools/sync-vendored-headers.sh), so compiling needs no engine checkout — the
// engine is a link-time dependency only.

// --- Products ----------------------------------------------------------------

var products: [Product] = [
    .library(name: "FlutterSwiftBridge", targets: ["FlutterSwiftBridge"]),
    .library(name: "Flutter", targets: ["Flutter"]),
    .library(name: "SwiftRuntime", targets: ["SwiftRuntime"]),
    .library(name: "CupertinoIcons", targets: ["CupertinoIcons"]),
    .library(name: "FluentSystemIcons", targets: ["FluentSystemIcons"]),
    // The terminal emulator core: dependency-free C, shared by TerminalApp
    // today and the TerminalView widget to come (docs/plans/terminal-widget.md).
    // Its public header is the compatibility boundary; test/core/conformance.c
    // is the contract's test.
    .library(name: "CTerminalCore", targets: ["CTerminalCore"]),
]

#if os(Linux)
products += [
    .library(name: "FlutterEmbedderBridge", targets: ["FlutterEmbedderBridge"]),
    .library(name: "FlutterDRMBridge", targets: ["FlutterDRMBridge"]),
    .library(name: "DmaBufBridge", targets: ["DmaBufBridge"]),
    // Desktop-session host: the engine's own GTK embedder (FlView/FlEngine in
    // Swift mode) instead of the Starling shell — window management, input,
    // IME and a11y come from the same code path real Flutter Linux apps use.
    // Separate product so shell/DRM consumers don't inherit GTK linkage.
    .library(name: "FlutterGTK", targets: ["FlutterGTK"]),
    // The host the examples run on — `runExampleApp` over GTKHost, plus the
    // engine-data bootstrap. A product, not just a target, because an outside
    // package cannot import a target: without this the eight-line terminal
    // (Examples/TerminalDemo, and the starter repo that mirrors it) is
    // reproducible only *inside* this package, which is precisely the claim
    // it exists to make.
    .library(name: "ExampleHost", targets: ["ExampleHost"]),
    // The demo, runnable on a stock desktop: swift run -c release FlutterDemo.
    // Named FlutterDemo, not FlutterDemoApp: the starling desktop ships an app
    // by that name in the same package graph, and SwiftPM requires target and
    // product names to be unique across it.
    .executable(name: "FlutterDemo", targets: ["FlutterDemo"]),
    // Ports of famous Flutter sample apps, hosted the same way as the demo.
    .executable(name: "CounterApp", targets: ["CounterApp"]),
    // The twenty-line terminal built on TerminalView (Examples/TerminalDemo).
    .executable(name: "TerminalDemo", targets: ["TerminalDemo"]),
    // The same widget, tiled: a split tree of terminals with draggable seams.
    .executable(name: "TerminalTiling", targets: ["TerminalTiling"]),
    .executable(name: "StartupNamerApp", targets: ["StartupNamerApp"]),
    .executable(name: "TodosApp", targets: ["TodosApp"]),
    // The calendar package (a kalender port: day/week/month views) as a
    // library plus its demo app.
    .library(name: "CalendarKit", targets: ["CalendarKit"]),
    .executable(name: "CalendarApp", targets: ["CalendarApp"]),
    // One shared dylib carrying the whole framework stack (plus the C shim
    // modules apps import directly). Apps that link this single product get
    // binaries with only their own code — the packaged desktop ships one
    // libFlutterShared.so instead of nine statically-duplicated frameworks.
    .library(name: "FlutterShared", type: .dynamic,
             targets: ["Flutter", "SwiftRuntime", "FlutterSwiftBridge",
                       "CupertinoIcons", "FluentSystemIcons",
                       "FlutterEmbedderBridge", "DmaBufBridge", "AtspiBridge"]),
]
#endif

#if os(macOS)
if iosBuild {
products += [
    // Mobile host: the engine's own iOS embedder (Flutter.framework) with the
    // engine in Swift mode — so the view, Metal surface, touch input, the
    // software keyboard and accessibility come from the same code path real
    // Flutter iOS apps use. The counterpart of FlutterCocoa on macOS.
    .library(name: "FlutterUIKit", targets: ["FlutterUIKit"]),
    // The C surface of the host, for an app whose own UIKit code (a document
    // browser, native toolbars) is plain Swift without C++ interop and so
    // cannot sit inside FlutterUIKit, whose importer must never see UIKit.
    .library(name: "FlutterUIKitBridge", targets: ["FlutterUIKitBridge"]),
]
} else {
products += [
    // Desktop host: the engine's own Cocoa embedder (FlutterMacOS.framework)
    // with the engine in Swift mode, rather than a hand-rolled view — so
    // window management, input, IME and accessibility come from the same code
    // path real Flutter macOS apps use. The counterpart of FlutterGTK on Linux
    // and FlutterWin32 on Windows.
    .library(name: "FlutterCocoa", targets: ["FlutterCocoa"]),
    // As on Linux: the example host, exported so an outside package can build
    // the same few-line app. Not in the iosBuild branch above — ExampleHost is
    // defined only for the desktop half of this platform.
    .library(name: "ExampleHost", targets: ["ExampleHost"]),
    // The classic `flutter create` counter, ported from Dart — the first
    // sample proven on this platform.
    .executable(name: "CounterApp", targets: ["CounterApp"]),
]
}
#endif

#if os(Windows)
products += [
    // Desktop host: the engine's own Win32 embedder (flutter_windows.dll) with
    // the engine in Swift mode, rather than a hand-rolled window — so window
    // management, input, IME and accessibility come from the same code path
    // real Flutter Windows apps use. The counterpart of FlutterGTK on Linux.
    .library(name: "FlutterWin32", targets: ["FlutterWin32"]),
    // As on Linux: the example host, exported so an outside package can build
    // the same few-line app.
    .library(name: "ExampleHost", targets: ["ExampleHost"]),
    // The classic `flutter create` counter, ported from Dart — the first
    // sample proven on this platform.
    .executable(name: "CounterApp", targets: ["CounterApp"]),
    // The twenty-line terminal built on TerminalView (Examples/TerminalDemo).
    .executable(name: "TerminalDemo", targets: ["TerminalDemo"]),
    // The same widget, tiled: a split tree of terminals with draggable seams.
    .executable(name: "TerminalTiling", targets: ["TerminalTiling"]),
    // Shell chrome: a status bar pinned to the top of the primary monitor.
    // Phase 0 of the Windows desktop port — see Examples/WinShellBar.
    .executable(name: "WinShellBar", targets: ["WinShellBar"]),
]
#endif

// --- Targets -----------------------------------------------------------------

// FlutterEmbedderBridge and DmaBufBridge are Linux-only targets (declared under
// #if os(Linux) below). Referencing them from the Flutter target on macOS — even
// with a .linux platform condition — makes SwiftPM require the targets to exist,
// so the dependency list itself must be gated by platform.
#if os(Linux)
let flutterDeps: [Target.Dependency] = [
    "FlutterSwiftBridge",
    .target(name: "SwiftRuntime"),
    .target(name: "CTerminalCore"),
    .target(name: "FlutterEmbedderBridge"),
    .target(name: "DmaBufBridge"),
    .target(name: "WaylandClipboardBridge"),
    .target(name: "AtspiBridge"),
]
#elseif os(Windows)
let flutterDeps: [Target.Dependency] = [
    "FlutterSwiftBridge",
    .target(name: "SwiftRuntime"),
    .target(name: "CTerminalCore"),
    .target(name: "CStarlingConPTY"),
]
#else
let flutterDeps: [Target.Dependency] = [
    "FlutterSwiftBridge",
    .target(name: "SwiftRuntime"),
    .target(name: "CTerminalCore"),
]
#endif

#if os(Linux)
let bridgeDeps: [Target.Dependency] = staticEngine
    ? ["FlutterSwiftBridgeCxx", "FlutterEngineStatic"]
    : ["FlutterSwiftBridgeCxx"]
#else
let bridgeDeps: [Target.Dependency] = ["FlutterSwiftBridgeCxx"]
#endif

var targets: [Target] = [
    // The terminal emulator core: dependency-free portable C (the widths
    // header is generated from python wcwidth — see the file's provenance
    // comment). Unconditional because the product is: Linux consumes it
    // today, Windows will through ConPTY. Public header starling_term.h is
    // the compatibility boundary; test/core/conformance.c is its contract.
    .target(name: "CTerminalCore"),
    // Main Swift target containing the dart:ui Swift implementation
    .target(
        name: "FlutterSwiftBridge",
        dependencies: bridgeDeps,
        swiftSettings: cxxInteropSettings,
        linkerSettings: engineLinkSettings + staticSystemLibs
    ),
    // C++ bridge module with modulemap pointing to engine headers
    .target(
        name: "FlutterSwiftBridgeCxx"
    ),
    // Flutter Framework target (Swift port of Flutter framework)
    .target(
        name: "Flutter",
        dependencies: flutterDeps,
        path: "Sources/Flutter",
        resources: [
            // TerminalView's bundled faces (see TerminalFontLoader).
            .copy("Terminal/Fonts/RobotoMono-Regular.ttf"),
            .copy("Terminal/Fonts/RobotoMono-Bold.ttf"),
            .copy("Terminal/Fonts/DejaVuSansMono-Regular.ttf"),
            .copy("Terminal/Fonts/DejaVuSansMono-Bold.ttf"),
            // Proportional, and last in the chain: the only face here with
            // braille, which every TUI spinner is made of.
            .copy("Terminal/Fonts/DejaVuSans.ttf"),
            .copy("Terminal/Fonts/DejaVu-LICENSE.txt"),
        ],
        // Language mode 5 restores the minimal concurrency checking this target
        // predates (tools-version 6.0 defaults every target to mode 6). It replaces
        // .unsafeFlags(["-strict-concurrency=minimal"]) and is a *safe* setting.
        //
        // Mode 5 is not a pure concurrency knob, though: it also turns bare regex
        // literals back off, and Foundation/Print.swift uses one
        // (`/^ *(?:[-+*] |[0-9]+[.):] )?/`), which fails to parse as
        // "unary operator cannot be separated from its operand". Re-enabling the
        // upcoming feature is itself safe, so the pair costs nothing.
        swiftSettings: cxxInteropSettings + [
            .swiftLanguageMode(.v5),
            .enableUpcomingFeature("BareSlashRegexLiterals"),
        ]
    ),
    // SwiftRuntime target -- Swift delegate that receives Shell->Framework calls
    .target(
        name: "SwiftRuntime",
        dependencies: ["FlutterSwiftBridge"],
        path: "Sources/SwiftRuntime",
        swiftSettings: cxxInteropSettings
    ),
    // CupertinoIcons -- Apple SF Symbols-style icon set (1,322 icons + TTF font)
    .target(
        name: "CupertinoIcons",
        dependencies: ["Flutter", "FlutterSwiftBridge"],
        path: "Sources/CupertinoIcons",
        resources: [
            .copy("Resources/CupertinoIcons.ttf"),
        ],
        swiftSettings: cxxInteropSettings
    ),
    // FluentSystemIcons -- the Fluent style's TYPEFACES, both of them: the
    // Fluent UI System Icons glyph font (MIT) and Selawik (SIL OFL),
    // Microsoft's metric-compatible stand-in for Segoe UI. Neither Segoe UI
    // nor Segoe Fluent Icons -- the fonts the Windows shell reads off the
    // machine it runs on -- can be redistributed; these two can, and Selawik
    // carries Segoe's advance widths so the layout transfers exactly.
    // FluentSystemIcons.swift is GENERATED: sdk/tools/gen-fluent-icons.py.
    .target(
        name: "FluentSystemIcons",
        dependencies: ["Flutter", "FlutterSwiftBridge"],
        path: "Sources/FluentSystemIcons",
        resources: [
            .copy("Resources/FluentSystemIcons-Regular.ttf"),
            .copy("Resources/Selawik-Regular.ttf"),
            .copy("Resources/Selawik-Semibold.ttf"),
        ],
        swiftSettings: cxxInteropSettings
    ),
    // Test targets
    .testTarget(
        name: "FlutterSwiftBridgeTests",
        dependencies: ["FlutterSwiftBridge"],
        swiftSettings: cxxInteropSettings,
        linkerSettings: engineLinkSettings
    ),
    .testTarget(
        name: "FlutterTests",
        dependencies: ["Flutter"],
        path: "Tests/FlutterTests",
        swiftSettings: cxxInteropSettings,
        linkerSettings: engineLinkSettings
    ),
    .testTarget(
        name: "SwiftRuntimeTests",
        dependencies: ["SwiftRuntime", "FlutterSwiftBridge"],
        path: "Tests/SwiftRuntimeTests",
        swiftSettings: cxxInteropSettings,
        linkerSettings: engineLinkSettings
    ),
]

// --- Darwin targets: macOS, or iOS under STARLING_IOS ------------------------

#if os(macOS)
if iosBuild {
targets += [
    // ObjC glue around the engine's iOS embedder: a FlutterViewController in
    // a UIWindow, with the engine in Swift mode. The vendored Flutter headers
    // stay inside this target — <UIKit/UIKit.h> and the Flutter* ObjC classes
    // must never reach the C++-interop importer. Same containment the Cocoa
    // bridge gives FlutterMacOS and the GTK bridge gives flutter_linux.
    //
    // No -rpath to the engine out-directory, unlike every other host here. An
    // iOS app cannot load a framework from an absolute path outside its own
    // bundle — the simulator would tolerate it, a device will not, and the
    // habit is the kind that works right up until the first device build. The
    // rpath is @executable_path/Frameworks instead, which is where the bundler
    // puts Flutter.framework and libswift_bridge.dylib, and -F here is a
    // link-time search path only.
    .target(
        name: "FlutterUIKitBridge",
        cSettings: [
            .unsafeFlags(["-fobjc-arc"]),
        ],
        linkerSettings: [
            .unsafeFlags([
                "-F\(engineOutDir)", "-framework", "Flutter",
                "-Xlinker", "-rpath", "-Xlinker", "@executable_path/Frameworks",
            ]),
        ]
    ),
    // The mobile host: the real Flutter iOS embedder, Swift-driven.
    .target(
        name: "FlutterUIKit",
        dependencies: [
            "Flutter",
            "FlutterSwiftBridge",
            .target(name: "SwiftRuntime"),
            .target(name: "FlutterUIKitBridge"),
        ],
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)]
    ),
    // Headless VoiceOver-bridge test; run on the iOS simulator.
    .testTarget(
        name: "FlutterUIKitTests",
        dependencies: ["FlutterUIKit", "Flutter"],
        path: "Tests/FlutterUIKitTests",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]
} else {
targets += [
    // ObjC glue around the engine's Cocoa embedder: a FlutterViewController in
    // an NSWindow, with the engine in Swift mode. The vendored FlutterMacOS
    // headers stay inside this target — <Cocoa/Cocoa.h> and the Flutter* ObjC
    // classes must never reach the C++-interop importer. Same containment the
    // GTK bridge gives flutter_linux and the Win32 bridge flutter_windows.
    //
    // -fobjc-arc because SwiftPM does not enable ARC for .m sources, and this
    // glue is written for it (__bridge / CFBridgingRetain, no manual retain).
    // -F/-framework rather than -l: the engine is a framework on this platform,
    // and its rpath entry is what lets the executable find it at run time.
    .target(
        name: "FlutterCocoaBridge",
        cSettings: [
            .unsafeFlags(["-fobjc-arc"]),
        ],
        linkerSettings: [
            .unsafeFlags([
                "-F\(engineOutDir)", "-framework", "FlutterMacOS",
                "-Xlinker", "-rpath", "-Xlinker", "\(engineOutDir)",
            ]),
        ]
    ),
    // The desktop host: the real Flutter macOS embedder, Swift-driven.
    .target(
        name: "FlutterCocoa",
        dependencies: [
            "Flutter",
            "FlutterSwiftBridge",
            .target(name: "SwiftRuntime"),
            .target(name: "FlutterCocoaBridge"),
        ],
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)]
    ),
    .testTarget(
        name: "FlutterCocoaTests",
        dependencies: ["FlutterCocoa", "Flutter"],
        path: "Tests/FlutterCocoaTests",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
    // Shared plumbing for the ported example apps: the engine-data bootstrap,
    // the run sequence, and the Material-look chrome. Same target as on Linux
    // and Windows, hosted on FlutterCocoa.
    .target(
        name: "ExampleHost",
        dependencies: [
            "Flutter",
            "FlutterCocoa",
            "FlutterSwiftBridge",
            "CupertinoIcons",
            .target(name: "SwiftRuntime"),
        ],
        path: "Examples/ExampleHost",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)]
    ),
    // The classic `flutter create` counter, ported from Dart.
    .executableTarget(
        name: "CounterApp",
        dependencies: [
            "Flutter",
            "ExampleHost",
            "FlutterSwiftBridge",
            "CupertinoIcons",
        ],
        path: "Examples/CounterApp",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]
}
#endif

// --- Windows-only targets ----------------------------------------------------

#if os(Windows)
targets += [
    // C glue around the engine's Win32 embedder: a top-level window hosting
    // the view controller's child HWND, with the engine in Swift mode. The
    // vendored flutter_windows headers stay inside this target — <windows.h>
    // defines several thousand macros and must never reach the C++-interop
    // importer. Same containment the GTK bridge gives flutter_linux.
    // ConPTY shim for the terminal's Windows PTY (moved from TerminalApp
    // with the TerminalSession extraction).
    .target(name: "CStarlingConPTY"),
    .target(
        name: "FlutterWin32Bridge",
        linkerSettings: [
            .unsafeFlags([
                "-L\(engineOutDir)", "-lflutter_windows.dll",
            ]),
            // DwmGetWindowAttribute, for the window manager's cloak test and
            // its extended-frame-bounds correction. flwin32_wm.c also carries
            // a #pragma comment(lib) for it — belt and braces, because a
            // missing dwmapi shows up only at link time, after a cold build.
            .linkedLibrary("dwmapi"),
            // GetDpiForMonitor, for the panel's points-to-pixels conversion.
            .linkedLibrary("shcore"),
            // The status bar's three readings: wifi signal, adapter state,
            // and the audio endpoint's volume.
            .linkedLibrary("wlanapi"),
            .linkedLibrary("iphlpapi"),
            // RoGetActivationFactory + HSTRING, for the notification
            // listener — the one WinRT API the shell consumes (see
            // flwin32_notifications.c for why raw ABI rather than C++/WinRT).
            .linkedLibrary("runtimeobject"),
            // WIC, for decoding the notification listener's app logos.
            .linkedLibrary("windowscodecs"),
            // SHLockShared/SHUnlockShared, for writing appbar results back
            // through the caller's SHAllocShared block (flwin32_tray.c).
            .linkedLibrary("shlwapi"),
            // StackWalk64/SymFromAddr, for the crash log's named stack
            // (flwin32_crashlog.c).
            .linkedLibrary("dbghelp"),
        ]
    ),
    // The desktop host: the real Flutter Windows embedder, Swift-driven.
    .target(
        name: "FlutterWin32",
        dependencies: [
            "Flutter",
            "FlutterSwiftBridge",
            .target(name: "SwiftRuntime"),
            .target(name: "FlutterWin32Bridge"),
        ],
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)]
    ),
    // Shared plumbing for the ported example apps: the engine-data bootstrap,
    // the run sequence, and the Material-look chrome. Same target as on Linux,
    // hosted on FlutterWin32 instead of FlutterGTK.
    .target(
        name: "ExampleHost",
        dependencies: [
            "Flutter",
            "FlutterWin32",
            "FlutterSwiftBridge",
            "CupertinoIcons",
            .target(name: "SwiftRuntime"),
        ],
        path: "Examples/ExampleHost",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)]
    ),
    // The classic `flutter create` counter, ported from Dart.
    .executableTarget(
        name: "CounterApp",
        dependencies: [
            "Flutter",
            "ExampleHost",
            "FlutterSwiftBridge",
            "CupertinoIcons",
        ],
        path: "Examples/CounterApp",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]
#endif

// --- Linux-only targets ------------------------------------------------------

#if os(Linux)
targets += [
    // Clang module exposing Flutter embedder API to Swift
    .target(
        name: "FlutterEmbedderBridge"
    ),
    // Clang module exposing DRM shell public API (fl_drm_view.h) to Swift
    .target(
        name: "FlutterDRMBridge"
    ),
    // Clang module wrapping GBM + SCM_RIGHTS + EGL DMA-BUF import helpers.
    // No cSettings: this target used to carry -I/usr/include/libdrm, but it
    // includes only <gbm.h>, EGL, GLES2 and libc — nothing here reaches a libdrm
    // header, directly or transitively. The flag was dead weight.
    .target(
        name: "DmaBufBridge",
        linkerSettings: [
            .linkedLibrary("gbm"),
            .linkedLibrary("EGL"),
            .linkedLibrary("GLESv2"),
        ]
    ),
    // The system clipboard for a Starling app, spoken as a zwlr_data_control
    // client on its own thread. Vendors the wayland-scanner output for the
    // protocol the same way shell/Sources/WaylandServer does, so no build-time
    // codegen step is needed.
    //
    // This does put libwayland-client on every Linux consumer of Flutter. That
    // is in keeping with what is already there — DmaBufBridge hangs gbm, EGL
    // and GLESv2 off the same target — and it buys a Clipboard that is not a
    // stub. wlclip_connect() returns NULL wherever data-control is absent, so
    // linking it off Starling costs nothing but the .so reference.
    .target(
        name: "WaylandClipboardBridge",
        exclude: ["wlr-data-control-unstable-v1.xml"],
        linkerSettings: [
            .linkedLibrary("wayland-client"),
        ]
    ),
    // AT-SPI server for screen readers (sd-bus loaded at run time, so nothing to link).
    .target(
        name: "AtspiBridge",
        linkerSettings: [.linkedLibrary("dl")]
    ),
    // System GTK 3 via pkg-config — supplies GTK/GLib include paths and libs
    // to dependents without hardcoding multiarch paths.
    .systemLibrary(
        name: "CGtk3",
        path: "Sources/CGtk3",
        pkgConfig: "gtk+-3.0",
        providers: [.apt(["libgtk-3-dev"])]
    ),
    // C glue around the engine's GTK embedder: FlView in a GtkWindow with the
    // engine in Swift mode. The vendored flutter_linux headers stay inside
    // this target — GTK types never reach the C++-interop importer.
    // In static mode the fl_* symbols come out of the engine archive (the
    // GTK embedder is merged into it) and epoxy — a dynamic dependency the
    // shared library would have carried as NEEDED — is declared explicitly.
    .target(
        name: "FlutterGTKBridge",
        dependencies: staticEngine
            ? ["CGtk3", "DmaBufBridge", "FlutterEngineStatic"]
            : ["CGtk3", "DmaBufBridge"],
        linkerSettings: staticEngine
            ? [.linkedLibrary("epoxy")]
            : [
                .unsafeFlags([
                    "-L\(engineOutDir)", "-lflutter_linux_gtk",
                    "-Xlinker", "-rpath", "-Xlinker", "\(engineOutDir)",
                ]),
            ]
    ),
    // The desktop-session host: the real Flutter Linux embedder, Swift-driven.
    .target(
        name: "FlutterGTK",
        dependencies: [
            "Flutter",
            "FlutterSwiftBridge",
            .target(name: "SwiftRuntime"),
            .target(name: "FlutterGTKBridge"),
        ],
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)]
    ),
    // The demo app (rotating boxes + frame-time graph) as a runnable proof
    // that the standalone framework can present on a normal desktop.
    .executableTarget(
        name: "FlutterDemo",
        dependencies: [
            "Flutter",
            "FlutterGTK",
            "FlutterSwiftBridge",
            .target(name: "SwiftRuntime"),
        ],
        path: "Examples/FlutterDemoApp",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]

// The ported example apps, appended separately: one more entry in the array
// literal above tips the manifest type-checker over its time budget.
//
// App targets live under Examples/ (explicit `path:`), keeping Sources/ to
// the SDK — the targets a consumer can depend on.
targets += [
    // Shared plumbing for the ported example apps: the engine-data bootstrap,
    // the GTK run sequence, and the Material-look chrome the classic samples
    // are styled with.
    .target(
        name: "ExampleHost",
        dependencies: [
            "Flutter",
            "FlutterGTK",
            "FlutterSwiftBridge",
            "CupertinoIcons",
            .target(name: "SwiftRuntime"),
        ],
        path: "Examples/ExampleHost",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)]
    ),
    // The classic `flutter create` counter, ported from Dart.
    .executableTarget(
        name: "CounterApp",
        dependencies: [
            "Flutter",
            "ExampleHost",
            "FlutterSwiftBridge",
            "CupertinoIcons",
        ],
        path: "Examples/CounterApp",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
    // The "Write your first Flutter app" codelab (startup_namer), ported.
    .executableTarget(
        name: "StartupNamerApp",
        dependencies: [
            "Flutter",
            "ExampleHost",
            "FlutterSwiftBridge",
            "CupertinoIcons",
        ],
        path: "Examples/StartupNamerApp",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
    // The todo-list classic, on the framework's FluentUI widget set.
    .executableTarget(
        name: "TodosApp",
        dependencies: [
            "Flutter",
            "ExampleHost",
            "FlutterSwiftBridge",
            "CupertinoIcons",
        ],
        path: "Examples/TodosApp",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]

// Appended separately for the same type-checker-budget reason as the block
// above. (TaskManagerApp lived here as an example; it moved to the desktop's
// apps/TaskManagerApp, booting through runStarlingApp — same code, either
// backend.)
// FLUTTER_SWIFT_NO_GSTREAMER=1 leaves the YouTube example out, for a box with
// no GStreamer development headers: every other target, the tests included,
// still builds. tools/run-tests.sh sets it when pkg-config cannot find
// gstreamer-app-1.0, since `swift test` builds every target in the package.
let withGStreamer = env("FLUTTER_SWIFT_NO_GSTREAMER", default: "0") != "1"
if withGStreamer {
products += [.executable(name: "YouTubeApp", targets: ["YouTubeApp"])]
targets += [
    // System GStreamer (core + appsink) via pkg-config, for the YouTube
    // example's software video path. Lives in Examples/ because only the
    // example apps use it — Sources/ stays SDK-only.
    .systemLibrary(
        name: "CGStreamer",
        path: "Examples/CGStreamer",
        pkgConfig: "gstreamer-app-1.0",
        providers: [.apt(["libgstreamer1.0-dev", "libgstreamer-plugins-base1.0-dev"])]
    ),
    // A YouTube player: yt-dlp searches and resolves streams, GStreamer
    // decodes, and each frame becomes a Skia image drawn by a CustomPaint —
    // no platform texture involved.
    .executableTarget(
        name: "YouTubeApp",
        dependencies: [
            "Flutter",
            "ExampleHost",
            "FlutterSwiftBridge",
            "CupertinoIcons",
            "CGtk3",
            "CGStreamer",
            "DmaBufBridge",
            "FlutterGTK",
        ],
        path: "Examples/YouTubeApp",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]
}

// The calendar port, appended separately for the same type-checker-budget
// reason as the block above.
targets += [
    // The calendar package (a port of werner-scholtz/kalender): the calendar
    // BLoC, view configurations, the event-overlap and multi-day layout
    // delegates, and the day/week/month views. It lives in Examples/ with the
    // app it serves — a ported third-party package, not part of the SDK — but
    // stays a library product so it can be depended on. Named CalendarKit
    // because a module literally named Calendar would fight Foundation's
    // Calendar type at every use site.
    .target(
        name: "CalendarKit",
        dependencies: [
            "Flutter",
            "FlutterSwiftBridge",
        ],
        path: "Examples/Calendar/Library",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)]
    ),
    // The calendar package's demo: a week view with a view switcher.
    .executableTarget(
        name: "CalendarApp",
        dependencies: [
            "Flutter",
            "CalendarKit",
            "ExampleHost",
            "FlutterSwiftBridge",
            "CupertinoIcons",
        ],
        path: "Examples/Calendar/App",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]

// The engine as a binary target (static mode only): one archive carrying the
// embedder core, the Swift bridge, the DRM view and the GTK embedder. Its
// module declares nothing — headers come from this package's targets; the
// artifact exists to be linked.
if staticEngine {
    if let local = staticBundleLocal {
        targets += [.binaryTarget(name: "FlutterEngineStatic", path: local)]
    } else {
        targets += [.binaryTarget(
            name: "FlutterEngineStatic",
            url: staticBundleURL,
            checksum: staticBundleChecksum
        )]
    }
}
#endif

// --- Cross-platform example apps ---------------------------------------------

// The twenty-line terminal: TerminalSession + TerminalView, nothing else.
// Declared as a product on BOTH Linux and Windows, so the target append must
// sit outside either platform's region — inside `#if os(Linux)` the Windows
// product dangled and SwiftPM refused the whole graph, so *nothing* built on
// Windows. ExampleHost is the Win32-hosted target there; CounterApp above is
// the same shape.
//
// Its own append — every targets literal here sits near the manifest
// type-checker's time budget, and one more entry in either tips it over.
#if os(Linux) || os(Windows)
targets += [
    .executableTarget(
        name: "TerminalDemo",
        dependencies: [
            "Flutter",
            "ExampleHost",
            "FlutterSwiftBridge",
        ],
        path: "Examples/TerminalDemo",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]

// The tiling workspace (Examples/TerminalTiling) — same dependencies as
// TerminalDemo, and its own append for the same reason: every targets
// literal here sits near the manifest type-checker's time budget.
targets += [
    .executableTarget(
        name: "TerminalTiling",
        dependencies: [
            "Flutter",
            "ExampleHost",
            "FlutterSwiftBridge",
        ],
        path: "Examples/TerminalTiling",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings
    ),
]
#endif

// Windows shell chrome (Examples/WinShellBar). Depends on FlutterWin32
// directly rather than through ExampleHost: it needs the panel placement and
// the monitor list, which are Win32-host concepts ExampleHost deliberately
// does not re-export. Its own append, for the time-budget reason above.
#if os(Windows)
targets += [
    .executableTarget(
        name: "WinShellBar",
        dependencies: [
            "Flutter",
            "FlutterSwiftBridge",
            "FlutterWin32",
            "CupertinoIcons",
        ],
        path: "Examples/WinShellBar",
        swiftSettings: cxxInteropSettings + [.swiftLanguageMode(.v5)],
        linkerSettings: engineLinkSettings + [
            // Ship the shell as a GUI-subsystem binary. The default is a
            // console (CUI) subsystem, so when Winlogon launches the shell
            // Windows allocates a console for it -- and on Win11 the console
            // host is Windows Terminal, whose window sits minimized in a
            // corner and cannot be hidden reliably (its GetConsoleWindow is a
            // hidden pseudoconsole stand-in, so the obvious hide targets
            // nothing visible; FreeConsole takes the whole session down).
            // GUI subsystem means no console is ever created, so there is no
            // host window to fight. /ENTRY:mainCRTStartup keeps the ordinary
            // C-runtime entry that calls Swift's main(), which /SUBSYSTEM:
            // WINDOWS would otherwise replace with a WinMain requirement.
            .unsafeFlags([
                "-Xlinker", "/SUBSYSTEM:WINDOWS",
                "-Xlinker", "/ENTRY:mainCRTStartup",
            ]),
        ]
    ),
]
#endif

// --- WebAssembly --------------------------------------------------------------
//
// STARLING_WASM=1, an environment variable for STARLING_IOS's reason: the
// manifest runs on the host and cannot see the target. It REPLACES the target
// list rather than adding to it, because the web build differs from every
// other at the root:
//
//   - No C++ interop. The WebAssembly Swift SDK cannot compile a module that
//     imports C++ (docs/plans/wasm.md), so `cxxInteropSettings` is on nothing.
//   - No engine to link. The renderer is skwasm, a separate wasm module whose
//     exports are this one's imports (CSkwasm), bound by the page.
//   - FlutterSwiftBridgeCxx is a SWIFT module of the same name
//     (Sources/FlutterSwiftBridgeWeb): the `flutter.swift_bridge.*` classes
//     re-made over skwasm, so FlutterSwiftBridge compiles unchanged.
//
// Build with build/web-app.sh.
let wasmBuild = !env("STARLING_WASM", default: "").isEmpty

if wasmBuild {
    // A reactor, not a command: the page calls in once per frame for as long
    // as the tab lives, so there is no `_start` that runs and exits.
    let reactor: [LinkerSetting] = [
        .unsafeFlags([
            "-Xclang-linker", "-mexec-model=reactor",
            "-Xlinker", "--export-if-defined=__main_argc_argv",
            // The shadow stack. The toolchain's default is small, and a
            // debug build of a deep widget tree walks off the end of it —
            // silently, into the heap, until malloc fails on a small object
            // many frames later. 16 MB. (--stack-first, which would make
            // an overflow trap instead, is refused: the driver fixes
            // --global-base=4096 and the two cannot be combined.)
            "-Xlinker", "-z", "-Xlinker", "stack-size=16777216",
        ]),
        // DWARF and the name section are a third of a release module and
        // the browser downloads them. A debug build keeps them: they are
        // what turns "RuntimeError: unreachable" into a stack trace.
        // STARLING_WASM_NAMES=1 keeps the names in a release build, for
        // build/tools/wasm-size.py --by-module.
        .unsafeFlags(
            env("STARLING_WASM_NAMES", default: "").isEmpty
                ? ["-Xlinker", "--strip-all"] : ["-Xlinker", "--strip-debug"],
            .when(configuration: .release)),
    ]
    // `import Foundation` autolinks the legacy Foundation module (the NS
    // layer), CoreFoundation and ICU: 42 MB, of which nothing is used once
    // the framework's few NS-layer calls are gone (build/web-app.sh --check
    // proves they are). The archives cannot merely be ordered after
    // FoundationEssentials — the linker takes a generic specialization from
    // whichever archive it meets first, and it meets the legacy one first —
    // so they are kept off the link line. docs/plans/wasm-size.md.
    let noLegacyFoundation: [SwiftSetting] = [
        .unsafeFlags(
            ["Foundation", "CoreFoundation", "FoundationInternationalization", "_FoundationICU"]
                .flatMap { ["-Xfrontend", "-disable-autolink-library", "-Xfrontend", $0] }
        ),
        // Size over speed for the web release: a tenth of the code for
        // nothing anyone can measure in a UI. (-conditional-runtime-records
        // was tried here and changes nothing on wasm: the linker cannot
        // drop a conformance record's type, which is what keeps unused
        // code alive on this target.)
        .unsafeFlags(["-Osize"], .when(configuration: .release)),
    ]
    let mode5: [SwiftSetting] = [
        .swiftLanguageMode(.v5),
        .enableUpcomingFeature("BareSlashRegexLiterals"),
    ]
    products = [
        .library(name: "Flutter", targets: ["Flutter"]),
        .library(name: "FlutterSwiftBridge", targets: ["FlutterSwiftBridge"]),
        .library(name: "SwiftRuntime", targets: ["SwiftRuntime"]),
        .library(name: "CupertinoIcons", targets: ["CupertinoIcons"]),
        .library(name: "FluentSystemIcons", targets: ["FluentSystemIcons"]),
        .library(name: "FlutterWeb", targets: ["FlutterWeb"]),
        .executable(name: "WebPixels", targets: ["WebPixels"]),
        .executable(name: "CounterApp", targets: ["CounterApp"]),
        .executable(name: "TodosApp", targets: ["TodosApp"]),
        .executable(name: "WebImages", targets: ["WebImages"]),
    ]
    targets = [
        .target(name: "CSkwasm"),
        .target(
            name: "FlutterSwiftBridgeCxx",
            dependencies: ["CSkwasm"],
            path: "Sources/FlutterSwiftBridgeWeb",
            swiftSettings: [.swiftLanguageMode(.v5)] + noLegacyFoundation
        ),
        .target(
            name: "FlutterSwiftBridge", dependencies: ["FlutterSwiftBridgeCxx"],
            swiftSettings: noLegacyFoundation
        ),
        .target(
            name: "SwiftRuntime",
            dependencies: ["FlutterSwiftBridge"],
            path: "Sources/SwiftRuntime",
            swiftSettings: noLegacyFoundation
        ),
        .target(
            name: "Flutter",
            dependencies: ["FlutterSwiftBridge", .target(name: "SwiftRuntime")],
            path: "Sources/Flutter",
            // Terminal/ is a pty; it has no meaning in a tab. No resources
            // either: Bundle cannot reach files here, fonts arrive by fetch.
            // RichText/ — the document editor's stack — only when an app
            // asks (build/web-app.sh sets STARLING_WASM_RICHTEXT=1 for a
            // --package build): its conformance records keep it linked
            // into an app that never mentions it, and the size gate's
            // CounterApp grew 80 KB in one week of Office work it does not
            // run. Nothing else in the module refers to it.
            exclude: env("STARLING_WASM_RICHTEXT", default: "").isEmpty
                ? ["Terminal", "RichText"] : ["Terminal"],
            swiftSettings: mode5 + noLegacyFoundation
        ),
        .target(
            name: "CupertinoIcons",
            dependencies: ["Flutter", "FlutterSwiftBridge"],
            path: "Sources/CupertinoIcons",
            exclude: ["Resources"],
            swiftSettings: noLegacyFoundation
        ),
        .target(
            name: "FluentSystemIcons",
            dependencies: ["Flutter", "FlutterSwiftBridge"],
            path: "Sources/FluentSystemIcons",
            exclude: ["Resources"],
            swiftSettings: noLegacyFoundation
        ),
        // The host: what FlutterCocoa is on macOS. The page is the embedder.
        .target(
            name: "FlutterWeb",
            dependencies: [
                "Flutter", "FlutterSwiftBridge", "FlutterSwiftBridgeCxx", "CSkwasm",
                .target(name: "SwiftRuntime"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)] + noLegacyFoundation
        ),
        .target(
            name: "ExampleHost",
            dependencies: [
                "Flutter", "FlutterWeb", "FlutterSwiftBridge", "CupertinoIcons",
            ],
            path: "Examples/ExampleHost",
            swiftSettings: [.swiftLanguageMode(.v5)] + noLegacyFoundation
        ),
        .executableTarget(
            name: "CounterApp",
            dependencies: ["Flutter", "ExampleHost", "FlutterSwiftBridge", "CupertinoIcons"],
            path: "Examples/CounterApp",
            swiftSettings: [.swiftLanguageMode(.v5)] + noLegacyFoundation,
            linkerSettings: reactor
        ),
        // The todo list: text fields, so the keyboard path is exercised.
        .executableTarget(
            name: "TodosApp",
            dependencies: ["Flutter", "ExampleHost", "FlutterSwiftBridge", "CupertinoIcons"],
            path: "Examples/TodosApp",
            swiftSettings: [.swiftLanguageMode(.v5)] + noLegacyFoundation,
            linkerSettings: reactor
        ),
        // A PNG decoded by the browser: the image path.
        .executableTarget(
            name: "WebImages",
            dependencies: ["Flutter", "ExampleHost", "FlutterSwiftBridge"],
            path: "Examples/WebImages",
            swiftSettings: [.swiftLanguageMode(.v5)] + noLegacyFoundation,
            linkerSettings: reactor
        ),
        // Milestone 0: skwasm driven directly, no framework.
        .executableTarget(
            name: "WebPixels",
            dependencies: ["CSkwasm"],
            path: "Examples/WebPixels",
            linkerSettings: reactor
        ),
    ]
}

// --- Package declaration -----------------------------------------------------

// macOS 14 / iOS 17 are the same line drawn twice: @Observable (the BLoC
// pattern's state container) is the Observation framework, which shipped in
// that pair. Both are declared on an iOS build — the manifest still runs on
// macOS and SwiftPM builds macOS-hosted plugins and tools from this package
// even when the products are cross-compiled.
#if os(macOS)
let platformConstraints: [SupportedPlatform] =
    iosBuild ? [.macOS(.v14), .iOS(.v17)] : [.macOS(.v14)]
#else
let platformConstraints: [SupportedPlatform] = []
#endif

let package = Package(
    name: "FlutterSwift",
    platforms: (wasmBuild || platformConstraints.isEmpty) ? nil : platformConstraints,
    products: products,
    targets: targets,
    cxxLanguageStandard: .cxx20
)
