// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

#include "include/FlutterCocoaBridge.h"

#import <Cocoa/Cocoa.h>

#include <stdio.h>
#include <stdlib.h>

// Direct inclusion of the vendored framework headers, the same way the GTK and
// Win32 bridges include theirs. They import each other by bare filename — the
// framework flattens macos/ and darwin/common/ into one Headers directory and
// the sources are written for that — so the vendored copies sit flat here and
// need no include path.
#import "flutter_macos/FlutterEngine.h"
#import "flutter_macos/FlutterViewController.h"

// FlutterDartProject's assets initializer is declared in
// FlutterDartProject_Internal.h, which the framework does not publish, so it
// cannot be reached through the vendored public headers. Redeclaring the
// selector is enough: ObjC dispatches by selector, the implementation is
// compiled into the framework we link, and nothing here needs the internal
// header's other contents.
//
// The alternative is the bundle-relative path
// (initWithPrecompiledDartBundle:), which resolves assets under
// Contents/Frameworks/App.framework — correct for a .app, and nothing a
// `swift build` executable has. Pointing at explicit paths is what the GTK and
// Win32 hosts do too (<exe dir>/data), so the three hosts agree.
@interface FlutterDartProject (StarlingAssets)
- (nonnull instancetype)initWithAssetsPath:(nonnull NSString*)assets
                               ICUDataPath:(nonnull NSString*)icuPath;
@end

// The engine's own embedder owns the view; ours is only the window that hosts
// it, so the state here is small. Strong references, because nothing else
// retains these: the window would otherwise be released as soon as create()
// returns, and AppKit would tear down the view controller with it.
struct FlCocoaHost {
  void* window;            // NSWindow*
  void* view_controller;   // FlutterViewController*
  void* engine;            // FlutterEngine*
  void* delegate;          // FlCocoaAppDelegate*
};

// Quits the loop when the window closes. A bare NSWindow does not terminate
// the app on close — without this the window disappears and the process keeps
// running with no way to reach it. (This is what NSApplicationMain gets from
// the nib's "terminate on last window closed"; a nib-less app has to say so.)
@interface FlCocoaAppDelegate : NSObject <NSApplicationDelegate>
@end

// Where files the system asks the app to open are sent (Swift's CocoaWindowedHost). Held here, not on the
// delegate, so a handler can be set before the host exists.
static FlCocoaOpenFilesHandler g_open_files_handler = NULL;

@implementation FlCocoaAppDelegate
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender {
  return YES;
}

// A double-click in Finder, Open With, a drop on the Dock icon, `open -a`: every way the system hands the app
// a document arrives here (with CFBundleDocumentTypes in Info.plist, which is what makes the app a candidate).
// Without this method AppKit answers "cannot open files in the ... format" and nothing opens. At launch the
// event comes in during [NSApp run], before the first event is processed, so a handler set beforehand sees it.
- (void)application:(NSApplication*)application openURLs:(NSArray<NSURL*>*)urls {
  NSMutableArray<NSString*>* paths = [NSMutableArray array];
  for (NSURL* url in urls) {
    if (url.isFileURL && url.path.length > 0) {
      [paths addObject:url.path];
    }
  }
  if (paths.count == 0) {
    return;
  }
  if (g_open_files_handler != NULL) {
    const char** list = (const char**)calloc(paths.count, sizeof(const char*));
    for (NSUInteger i = 0; i < paths.count; i++) {
      list[i] = paths[i].fileSystemRepresentation;
    }
    g_open_files_handler(list, (int32_t)paths.count);
    free(list);
  } else {
    fprintf(stderr, "[FlCocoaHost] %lu file(s) to open, but no handler is set\n", (unsigned long)paths.count);
  }
  // Bring the window forward, as the Dock or Finder would expect of an app that just opened a file
  // (not under STARLING_WINDOW_BACKGROUND, which keeps the app from taking focus).
  const char* background = getenv("STARLING_WINDOW_BACKGROUND");
  if (background == NULL || background[0] == '\0' || background[0] == '0') {
    [application activateIgnoringOtherApps:YES];
  }
}
@end

void flcocoa_set_open_files_handler(FlCocoaOpenFilesHandler handler) {
  g_open_files_handler = handler;
}

// A menu bar with one item: Quit. An app with no menu at all still shows its
// name in the menu bar under the Regular activation policy, but ⌘Q does
// nothing — the shortcut is a menu item's key equivalent, not a system
// binding, so without this the only way out is the window's close button.
// A .app gets this from MainMenu.nib; a bare executable has to build it.
static void install_minimal_menu(NSApplication* app, const char* title) {
  NSString* name = [NSString stringWithUTF8String:title != NULL ? title : "Flutter"];
  NSMenu* bar = [[NSMenu alloc] init];
  NSMenuItem* appItem = [[NSMenuItem alloc] init];
  [bar addItem:appItem];
  NSMenu* appMenu = [[NSMenu alloc] init];
  [appMenu addItemWithTitle:[@"Quit " stringByAppendingString:name]
                     action:@selector(terminate:)
              keyEquivalent:@"q"];
  appItem.submenu = appMenu;
  app.mainMenu = bar;
}

FlCocoaHost* flcocoa_host_create(const char* title,
                                 int32_t width,
                                 int32_t height,
                                 const char* assets_path,
                                 const char* icu_data_path,
                                 const void* runtime_controller) {
  if (![NSThread isMainThread]) {
    fprintf(stderr, "[FlCocoaHost] must be created on the main thread\n");
    return NULL;
  }
  if (assets_path == NULL || icu_data_path == NULL) {
    fprintf(stderr, "[FlCocoaHost] assets_path and icu_data_path are required\n");
    return NULL;
  }

  @autoreleasepool {
    NSApplication* app = [NSApplication sharedApplication];
    // Regular, not Accessory/Prohibited: a bare Mach-O executable launched from
    // a terminal is treated as a background process by default, so its windows
    // never take focus and no menu bar or Dock tile appears. An app bundle gets
    // this from Info.plist; we have no bundle, so say it here.
    [app setActivationPolicy:NSApplicationActivationPolicyRegular];

    FlCocoaAppDelegate* delegate = [[FlCocoaAppDelegate alloc] init];
    app.delegate = delegate;
    install_minimal_menu(app, title);

    FlutterDartProject* project = [[FlutterDartProject alloc]
        initWithAssetsPath:[NSString stringWithUTF8String:assets_path]
               ICUDataPath:[NSString stringWithUTF8String:icu_data_path]];

    FlutterEngine* engine =
        [[FlutterEngine alloc] initWithName:@"starling"
                                    project:project
                     allowHeadlessExecution:NO];
    if (engine == nil) {
      fprintf(stderr, "[FlCocoaHost] could not create the engine\n");
      return NULL;
    }

    // initWithEngine: registers the controller with the engine (CommonInit ->
    // addViewController:), which is what satisfies runSwift's "no view
    // controller without headless mode" check below. The view itself is not
    // loaded yet — that happens when the window takes it as its content.
    FlutterViewController* controller =
        [[FlutterViewController alloc] initWithEngine:engine nibName:nil bundle:nil];

    NSRect frame = NSMakeRect(0, 0, width, height);
    NSWindow* window = [[NSWindow alloc]
        initWithContentRect:frame
                  styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                             NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    window.title = [NSString stringWithUTF8String:title != NULL ? title : "Flutter"];
    window.releasedWhenClosed = NO;

    // Load the view before running the engine, and run the engine before the
    // window is shown. Both halves of that matter, and they are what pins this
    // between the two things the embedder does on its own:
    //
    //  - contentViewController loads the view (loadView needs only the Metal
    //    device, which the engine has from its own init). The engine's run
    //    sends the initial FlutterWindowMetricsEvent for every registered
    //    controller, and updateWindowMetricsForViewController returns early
    //    for a controller whose view is not loaded — so running first means
    //    the engine never learns the view's size, and nothing composites.
    //    Upstream gets this ordering for free: it runs the engine from
    //    viewWillAppear, by which point the view exists.
    //  - The window is NOT shown yet. Showing it fires viewWillAppear, which
    //    launches the engine itself if it is not already running — through
    //    runWithEntrypoint:, the Dart path. Getting there first is what makes
    //    this Swift mode rather than an engine looking for a Dart isolate.
    window.contentViewController = controller;

    // Re-apply the size, then centre. Assigning contentViewController makes
    // AppKit resize the window to the view's *fitting size*, and a FlutterView
    // is a bare NSView with no intrinsic content size and no constraints — so
    // the requested 480x720 collapses to a 1pt-wide sliver of title bar. The
    // window is still there and the engine still renders into it, which is the
    // confusing part: frames flow, the widget tree builds, and there is simply
    // nothing on screen to see. Setting the content size afterwards is what
    // Flutter's own macOS runner does (MainFlutterWindow sets its frame after
    // assigning the controller).
    [window setContentSize:NSMakeSize(width, height)];
    [window center];

    // Optional explicit placement, for the same reason the callers expose the
    // size: putting this window beside another terminal is the only way to
    // film or measure the two head-to-head. Top-left corner in points from
    // the main screen's top-left; both unset (or empty — an empty env var
    // must mean "unset", never "0") keeps the centred default.
    const char* pos_x = getenv("STARLING_WINDOW_X");
    const char* pos_y = getenv("STARLING_WINDOW_Y");
    if (pos_x != NULL && pos_x[0] != '\0' && pos_y != NULL && pos_y[0] != '\0') {
      NSRect screen = [NSScreen mainScreen].frame;
      [window setFrameTopLeftPoint:NSMakePoint(NSMinX(screen) + strtod(pos_x, NULL),
                                               NSMaxY(screen) - strtod(pos_y, NULL))];
    }

    if (![engine runSwiftWithRuntimeCallbacks:runtime_controller]) {
      fprintf(stderr, "[FlCocoaHost] the engine refused to start in Swift mode "
                      "(assets: %s, icu: %s)\n",
              assets_path, icu_data_path);
      return NULL;
    }

    FlCocoaHost* host = (FlCocoaHost*)calloc(1, sizeof(FlCocoaHost));
    if (host == NULL) {
      return NULL;
    }
    // CFBridgingRetain: these outlive the autorelease pool and the C caller has
    // no ARC to keep them alive.
    host->window = (void*)CFBridgingRetain(window);
    host->view_controller = (void*)CFBridgingRetain(controller);
    host->engine = (void*)CFBridgingRetain(engine);
    host->delegate = (void*)CFBridgingRetain(delegate);
    return host;
  }
}

void flcocoa_host_show(FlCocoaHost* host) {
  if (host == NULL) {
    return;
  }
  @autoreleasepool {
    NSWindow* window = (__bridge NSWindow*)host->window;
    // STARLING_WINDOW_BACKGROUND=1: on screen, behind everything, never
    // active — for looking at the app (screencapture -l by window id) while
    // someone else is using the machine; it takes no focus and no keys.
    const char* background = getenv("STARLING_WINDOW_BACKGROUND");
    if (background != NULL && background[0] != '\0' && background[0] != '0') {
      [window orderBack:nil];
      return;
    }
    [window makeKeyAndOrderFront:nil];
    // The window is created before the app finishes launching, so it needs an
    // explicit activation to come to the front of a terminal-launched process.
    [NSApp activateIgnoringOtherApps:YES];
    // Keyboard input goes to the first responder; the FlutterView is what the
    // embedder listens on.
    [window makeFirstResponder:window.contentViewController.view];
  }
}

void flcocoa_host_run(FlCocoaHost* host) {
  if (host == NULL) {
    return;
  }
  // Nothing to drain the main queue here, unlike the GTK and Win32 hosts. On
  // Darwin libdispatch installs the main queue onto the main run loop itself
  // (_dispatch_main_queue_callback_4CF is CFRunLoop's own hook), so
  // DispatchQueue.main and @MainActor work under [NSApp run] with nothing
  // added. Those hosts wait on the same libdispatch wakeup handle CFRunLoop
  // is using for us right here; they just have to ask for it by hand.
  [NSApp run];
}

// The same table FlutterMacOS's own mouse-cursor plugin keeps, minus the
// image-backed cursors it draws for the diagonal resizes (those get the
// closest AppKit cursor here).
static NSCursor* FlCocoaCursorForKind(NSString* kind) {
  if ([kind isEqualToString:@"text"]) return NSCursor.IBeamCursor;
  if ([kind isEqualToString:@"click"]) return NSCursor.pointingHandCursor;
  if ([kind isEqualToString:@"forbidden"] || [kind isEqualToString:@"noDrop"]) return NSCursor.operationNotAllowedCursor;
  if ([kind isEqualToString:@"grab"]) return NSCursor.openHandCursor;
  if ([kind isEqualToString:@"grabbing"]) return NSCursor.closedHandCursor;
  if ([kind isEqualToString:@"contextMenu"]) return NSCursor.contextualMenuCursor;
  if ([kind isEqualToString:@"copy"]) return NSCursor.dragCopyCursor;
  if ([kind isEqualToString:@"alias"]) return NSCursor.dragLinkCursor;
  if ([kind isEqualToString:@"disappearing"]) return NSCursor.disappearingItemCursor;
  if ([kind isEqualToString:@"precise"]) return NSCursor.crosshairCursor;
  if ([kind isEqualToString:@"verticalText"]) return NSCursor.IBeamCursorForVerticalLayout;
  if ([kind isEqualToString:@"resizeLeftRight"] || [kind isEqualToString:@"resizeColumn"]) return NSCursor.resizeLeftRightCursor;
  if ([kind isEqualToString:@"resizeUpDown"] || [kind isEqualToString:@"resizeRow"]) return NSCursor.resizeUpDownCursor;
  if ([kind isEqualToString:@"resizeUp"]) return NSCursor.resizeUpCursor;
  if ([kind isEqualToString:@"resizeDown"]) return NSCursor.resizeDownCursor;
  if ([kind isEqualToString:@"resizeLeft"]) return NSCursor.resizeLeftCursor;
  if ([kind isEqualToString:@"resizeRight"]) return NSCursor.resizeRightCursor;
  if ([kind isEqualToString:@"resizeUpLeftDownRight"] || [kind isEqualToString:@"resizeUpLeft"]
      || [kind isEqualToString:@"resizeDownRight"]) {
    if (@available(macOS 15.0, *)) return [NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionTopLeft inDirections:NSCursorFrameResizeDirectionsAll];
    return NSCursor.crosshairCursor;
  }
  if ([kind isEqualToString:@"resizeUpRightDownLeft"] || [kind isEqualToString:@"resizeUpRight"]
      || [kind isEqualToString:@"resizeDownLeft"]) {
    if (@available(macOS 15.0, *)) return [NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionTopRight inDirections:NSCursorFrameResizeDirectionsAll];
    return NSCursor.crosshairCursor;
  }
  if ([kind isEqualToString:@"none"]) {
    static NSCursor* blank = nil;
    if (blank == nil) {
      NSImage* image = [[NSImage alloc] initWithSize:NSMakeSize(1, 1)];
      blank = [[NSCursor alloc] initWithImage:image hotSpot:NSZeroPoint];
    }
    return blank;
  }
  return NSCursor.arrowCursor;
}

void flcocoa_host_set_cursor(FlCocoaHost* host, const char* kind) {
  if (host == NULL || kind == NULL) {
    return;
  }
  @autoreleasepool {
    [FlCocoaCursorForKind([NSString stringWithUTF8String:kind]) set];
  }
}

void flcocoa_host_set_title(FlCocoaHost* host, const char* title) {
  if (host == NULL || title == NULL) {
    return;
  }
  @autoreleasepool {
    NSWindow* window = (__bridge NSWindow*)host->window;
    window.title = [NSString stringWithUTF8String:title];
  }
}

// Off the key or pointer handler that asked, on the next turn of the run
// loop, with the window marked as able to go full screen: a toggle sent
// from inside an event callback, or to a window mid-transition, is dropped
// silently by AppKit — seen as a slide show that sometimes stayed windowed.
// One retry after the transition's length covers the mid-transition case.
static void flcocoa_set_fullscreen_attempt(NSWindow* window, BOOL want, int tries) {
  dispatch_async(dispatch_get_main_queue(), ^{
    window.collectionBehavior |= NSWindowCollectionBehaviorFullScreenPrimary;
    BOOL isFullscreen = (window.styleMask & NSWindowStyleMaskFullScreen) != 0;
    if (isFullscreen == want) {
      return;
    }
    [window makeKeyAndOrderFront:nil];
    [window toggleFullScreen:nil];
    if (tries > 0) {
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(900 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        BOOL now = (window.styleMask & NSWindowStyleMaskFullScreen) != 0;
        if (now != want) {
          flcocoa_set_fullscreen_attempt(window, want, tries - 1);
        }
      });
    }
  });
}

void flcocoa_host_set_fullscreen(FlCocoaHost* host, int32_t fullscreen) {
  if (host == NULL) {
    return;
  }
  @autoreleasepool {
    NSWindow* window = (__bridge NSWindow*)host->window;
    flcocoa_set_fullscreen_attempt(window, fullscreen != 0, 1);
  }
}
