// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import FlutterSwiftBridge
import Foundation

extension RichDocumentController {
    /// S-TX-3: the bullet or number's size (a share of the text's, 1 = the text's) and colour of the caret's paragraph; nil is the text's own.
    public var currentBulletLook: (scale: Double?, color: Color?) {
        let s = document.paragraphs[document.clamped(selection.focus).paragraph].style
        return (s.bulletScale, s.bulletColor)
    }

    /// Gives every selected list item's bullet or number this size and colour (nil: the text's own), as one undo step.
    public func setBulletLook(scale: Double?, color: Color?) {
        applyParagraphStyle { s in
            guard s.list != nil else { return }
            s.bulletScale = scale
            s.bulletColor = color
        }
    }
}
