// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// U-TOUCH-4: the iPad's on-screen keyboard must not cover the text being typed. The window does not shrink when the
// keyboard rises (only its bottom inset grows), so the app's own area is kept above it here, and each editor, finding
// its view shorter, scrolls its caret back into sight: Word's page, a Slides text box (the slide keeps its size and pans), a Sheets cell.

import Flutter
import FlutterSwiftBridge
import Foundation

enum OfficeKeyboard {
    /// Fires (on the main queue) after any change to the window's metrics, the keyboard's inset among them.
    static let changed = ChangeNotifier()
    /// A keyboard cover in points, for tests (there is no keyboard to raise there); nil reads the window's.
    static var coverForTesting: Double? { didSet { changed.notifyListeners() } }
    private static var _hooked = false

    /// Listen for metrics changes once per process (every window's root asks; the first one hooks).
    static func hook() {
        guard !_hooked else { return }
        _hooked = true
        let previous = PlatformDispatcher.instance.onMetricsChanged
        PlatformDispatcher.instance.onMetricsChanged = {
            previous?()
            DispatchQueue.main.async { changed.notifyListeners() }
        }
    }
}

/// The app's area above the on-screen keyboard: its child is the window less what the keyboard covers.
final class KeyboardRoom: StatefulWidget {
    let child: Widget
    init(child: Widget) { self.child = child; super.init() }
    override func createState() -> State<StatefulWidget> { KeyboardRoomState() }
}

final class KeyboardRoomState: State<StatefulWidget> {
    private var _cover = 0.0

    override func initState() {
        super.initState()
        OfficeKeyboard.changed.addListener({ [weak self] in
            guard let self, self.mounted, let context = self.context else { return }
            let c = ContextMenuBuilder.keyboardCover(context)
            if c != self._cover { self.setState { self._cover = c } }
        }, owner: self)
    }

    override func dispose() {
        OfficeKeyboard.changed.removeListeners(owner: self)
        super.dispose()
    }

    override func build(_ context: any BuildContext) -> Widget {
        _cover = ContextMenuBuilder.keyboardCover(context)
        let child = (widget as! KeyboardRoom).child
        return Padding(padding: EdgeInsets(left: 0, top: 0, right: 0, bottom: _cover), child: child)
    }
}
