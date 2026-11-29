# CLAUDE.md

Starling SDK: the Flutter framework ported to Swift, driven by the Flutter
engine's C core. No Dart VM. (The SwiftPM package name remains `FlutterSwift`.)

## Layout

- `Sources/` — SDK targets only (the framework, bridges, and the three windowed
  hosts: `FlutterGTK` on Linux, `FlutterCocoa` on macOS, `FlutterWin32` on
  Windows, each with a `*Bridge` target holding the platform C/ObjC glue).
- `Examples/` — everything app-related: `FlutterDemoApp`, the ported samples,
  their shared `ExampleHost`, and `Examples/Calendar/` (the kalender port:
  `Library/` is the `CalendarKit` target, `App/` is `CalendarApp`).

## Build and test

```bash
swift build -c release
tools/run-tests.sh        # not `swift test` — see README (Ubuntu 26.04 <cmath> clash)
```

## The hosts, and the one thing they must each get right

Every host starts the engine in **Swift mode** and then runs the platform's own
event loop. What differs is when the embedder would otherwise start a *Dart*
engine on its own, and each host is pinned around that moment:

- **GTK** — the engine starts when the view realizes, so
  `fl_engine_set_swift_runtime` is set before the window is shown.
- **Win32** — the engine starts inside view-controller creation, so Swift mode
  is set on the engine before that call.
- **Cocoa** — `FlutterViewController.viewWillAppear` calls `runWithEntrypoint:`
  if the engine is not already running. So the order in `flcocoa_host.m` is
  load the view (assign `contentViewController`), *then* run the engine, *then*
  show the window — and both halves matter. Running before the view loads means
  the engine's initial `FlutterWindowMetricsEvent` is skipped
  (`updateWindowMetricsForViewController` returns early for an unloaded view)
  and nothing composites; showing before running hands you a Dart isolate.
- **UIKit** — the mirror image of Cocoa: `FlutterViewController.initWithEngine:`
  takes an engine as given and never starts one (`initWithProject:` is the path
  that would), so there is no race to win. What is forced instead is the
  *shape*: `UIApplicationMain` owns the launch sequence and never returns, so
  the engine can only be built inside a delegate callback, the widget tree is
  mounted from there, and `UIKitHost` therefore has no create/mount/run split
  like the other three. That is why `windowedHostBoot`'s `root` is `@escaping`.

**The UIKit host insets its view, and every app depends on it.** The
FlutterViewController is a child of `FlUIKitRootViewController`, pinned to the
safe-area layout guide rather than made the window's root. The framework has
no MediaQuery padding and no `SafeArea` widget — it grew up on a desktop,
where nothing overlaps a window — so a tree given the whole screen draws its
first row under the status bar. If a `SafeArea` is ever ported, this is what
it replaces.

**macOS-only build note.** The engine is `FlutterMacOS.framework` plus a
separate `libswift_bridge.dylib`, and `--mac-cpu arm64` decides both the ABI
and the output directory (`out/host_debug_arm64`). Full commands in the
README's *Building → macOS*.

**That separate dylib has its own ICU, and it starts empty.** The bridge
statically links its own Skia, skparagraph, fml and ICU; the framework's
shell loads `icudtl.dat` into the *framework's* ICU only. Until `CocoaHost`
called `flutter.swift_bridge.InitializeICU(path)` (engine 79ed5f071e6), every
wrapped paragraph on macOS broke between characters, not words — a symptom
that reads as a layout bug in whatever widget you are looking at, and cost
an afternoon chasing `TextPainter` before the probe was a plain `Text`. A
new host that links the bridge as its own library must make the same call
before any paragraph is built; hosts whose bridge lives inside the engine
library (GTK, DRM, Win32) need nothing.

**The same dylib has its own Skia, and its typeface IDs collide with the
engine's.** Both copies number typefaces from 1, and the engine's
rasterizer keys glyph strikes by (typeface ID, size). A font the app loads
through the bridge therefore shares an ID with some system font the chrome
uses, and the moment both are drawn at one device size the second is
painted from the first's strike — right glyphs at wrong advances, or the
wrong glyphs outright ("Liberation Sans at exactly 14pt is stretched",
"10.5pt body text is accented capitals"). Layout is untouched, so widths
measure fine and only the pixels are wrong. The bridge now starts its
counter four million IDs up (`font_collection_bridge.cc`); any new host that
links the bridge as its own library inherits that. If glyphs of one font
appear in another at one size only, this is where to look first.

**The same dylib has its own flow, so the engine's raster cache must stay
off on Apple.** The bridge builds the layer tree with its own copy of the
layer and raster-cache code. Handed the engine's raster cache at preroll, that
copy rasterized into the engine's GrDirectContext with its own Skia: its draw
ops sat in the engine's flush, and the engine freed a string the bridge's
Skia had made ("pointer being freed was not allocated", in the Metal
pipeline builder; every few prints from Save as PDF on the Mac). Engine
d6c1ad7f57 turns the raster cache off for the Swift shell on Mac and iOS
(and stops the bridge exporting operator new/delete). Measured cost on the
Mac: none (typing, scrolling, a pictures deck all within noise). The way to
have the cache back is one copy of flow, not turning it on again.

## Widget composition: use the trailing-closure result builders

`Sources/Flutter/Widgets/ResultBuilders.swift` gives every common container a
trailing-closure overload (`ChildrenBuilder` for `children:`, `ChildBuilder`
for `child:`). Prefer it over building `var children: [Widget]` imperatively
or standing a `SizedBox` in for "no child" — `if`, `if let`, `switch`, and
`for` work directly in the block, and a helper returning `Widget?` splices in
as zero-or-one children:

```swift
Column(crossAxisAlignment: .stretch) {
    HeaderRow()
    if state.showLane { _buildLane() }        // _buildLane() -> Widget? also works
    for date in dates { Expanded { DayCell(date) } }
}
```

Both spellings compile to the identical tree, and the ported
`children: [Widget]` / `child:` initializers remain the canonical 1:1 Dart
mapping — keep the array form where the children are a data-driven `.map`
(e.g. `LayoutId`-keyed tiles for a `CustomMultiChildLayout`), and note that
some widgets (`GestureDetector`, inherited widgets) have no builder overload.
When adding a builder overload, mirror the wrapped initializer's parameters
exactly, defaults included — a divergence is silently unexpressible in the
builder spelling rather than an error.

## App state: the BLoC pattern

Apps and app-level packages (see `Examples/Calendar/Library/CalendarBloc.swift`,
modeled on the desktop's `FileExplorerBloc`) use one value-type `State` struct,
one `Event` enum, and an `@Observable` bloc whose `add(_:)` is the only way the
UI mutates anything. Widgets read `bloc.state`, dispatch events, and rebuild
through `withObservationTracking` — not controllers, callbacks, or
`ValueNotifier` subscriptions.

## Listeners have no identity; register them under an owner

Swift closures cannot be compared, so `removeListener(closure)` cannot find
"the one that was added": it removes the most recently added *unkeyed*
listener, which is right only while the notifier has one. Anything that
subscribes to a notifier it may share — a render object on an animation, a
scroll position, a painter's repaint listenable — registers with
`addListener(_:owner: self)` and unsubscribes with `removeListeners(owner:
self)`; the store (`ListenerList`) removes exactly those. Every framework
`Listenable` implements both; a forwarder that forgets to forward the keyed
pair leaks its listeners rather than removing someone else's.

`RenderObject.attach`/`detach` recurse (since 2026-09), so the attach-gated
subscription that upstream uses is the mechanism here too: subscribe in
`attach`, unsubscribe in `detach`, swap in the setter only `if attached`.
Do not subscribe at init "because attach never runs" — it does now.
