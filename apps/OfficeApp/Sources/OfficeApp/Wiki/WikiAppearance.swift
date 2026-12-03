// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

import Flutter
import FlutterSwiftBridge

/// The document-management visual language, scoped to the Wiki shell.
/// Page formatting continues to come from the Writer document.
enum WikiAppearance {
    static let blue = Color(0xFF2449DF), ink = Color(0xFF132442), muted = Color(0xFF536782)
    static let paper = Color(0xFFF7F9FF), line = Color(0xFFE3E9FA), white = Color(0xFFFFFFFF)
    static let selection = Color(0xFFEAF0FF)
    static let accent = AccentColor(swatch: [
        "darkest": Color(0xFF142B92), "darker": Color(0xFF1D3BB7),
        "dark": blue, "normal": blue, "light": Color(0xFF6C85EA),
        "lighter": Color(0xFFA9B8F3), "lightest": selection,
    ])
    static func text(_ size: Double = 15, bold: Bool = false, color: Color = ink) -> Flutter.TextStyle {
        Flutter.TextStyle(color: color, fontSize: size, fontWeight: bold ? .w700 : .w400, fontFamily: "Carlito")
    }
    /// The blog's text face (the same Libre Franklin the front page uses).
    static func franklin(_ size: Double, bold: Bool = false, color: Color = ink) -> Flutter.TextStyle {
        Flutter.TextStyle(color: color, fontSize: size, fontWeight: bold ? .w700 : .w400, fontFamily: "Libre Franklin")
    }
    static var theme: FluentThemeData {
        FluentThemeData(brightness: .light, typography: Typography(
            title: text(30, bold: true), subtitle: text(22, bold: true),
            bodyStrong: text(15, bold: true), body: text(), caption: text(13, color: muted)),
            fontFamily: "Carlito", accentColor: accent, scaffoldBackgroundColor: paper,
            menuColor: white, selectionColor: selection,
            minimumTouchTarget: SystemDisplay.current.touchFirst ? DisplaySettings.touchTarget : 0)
    }
    static func button(primary: Bool = false) -> ButtonStyle {
        ButtonStyle(
            textStyle: WidgetStatePropertyAll<Flutter.TextStyle?>(text(15, bold: true)),
            backgroundColor: WidgetStatePropertyHelper.resolveWith { states -> Color? in
                if states.isDisabled { return primary ? Color(0xFF9AAAEF) : paper }
                if states.isPressed { return primary ? Color(0xFF1D3BB7) : selection }
                if states.isHovered { return primary ? Color(0xFF3157E6) : paper }
                return primary ? blue : white
            },
            foregroundColor: WidgetStatePropertyHelper.resolveWith { states -> Color? in
                primary ? white : states.isDisabled ? muted : ink
            },
            padding: WidgetStatePropertyAll<EdgeInsets?>(EdgeInsets(horizontal: 16, vertical: 11)),
            shape: WidgetStatePropertyAll<(any ShapeBorder)?>(RoundedRectangleBorder(
                side: BorderSide(color: line), borderRadius: BorderRadius.circular(7))))
    }
    /// The blog reader's toolbar: quiet, so the post and its document come first. `dark` follows the visitor's
    /// colour scheme (the page's header and footer are dark too; the document itself stays white paper).
    static func quietButton(dark: Bool, active: Bool = false) -> ButtonStyle {
        let fg = dark ? Color(0xFFB4BBC6) : Color(0xFF4A5565)
        let line = dark ? Color(0xFF2B323C) : Color(0xFFDAD7CF)
        let hover = dark ? Color(0xFF1C222A) : Color(0xFFF1EFE9)
        let on = dark ? Color(0xFF232B38) : Color(0xFFE9ECF8)
        return ButtonStyle(
            textStyle: WidgetStatePropertyAll<Flutter.TextStyle?>(Flutter.TextStyle(color: fg, fontSize: 14, fontWeight: .w500, fontFamily: "Libre Franklin")),
            backgroundColor: WidgetStatePropertyHelper.resolveWith { states -> Color? in
                if states.isHovered || states.isPressed { return hover }
                return active ? on : Color(0x00000000)
            },
            foregroundColor: WidgetStatePropertyHelper.resolveWith { states -> Color? in states.isDisabled ? fg.withOpacity(0.45) : fg },
            padding: WidgetStatePropertyAll<EdgeInsets?>(EdgeInsets(horizontal: 12, vertical: 8)),
            shape: WidgetStatePropertyAll<(any ShapeBorder)?>(RoundedRectangleBorder(
                side: BorderSide(color: line), borderRadius: BorderRadius.circular(8))))
    }
    static func quietButtons(dark: Bool) -> ButtonThemeData {
        ButtonThemeData(defaultButtonStyle: quietButton(dark: dark), filledButtonStyle: quietButton(dark: dark, active: true))
    }
    static let buttons = ButtonThemeData(defaultButtonStyle: button(), filledButtonStyle: button(primary: true))
    static func field(_ controller: TextEditingController, placeholder: String, obscure: Bool = false,
                      autofocus: Bool = false, enabled: Bool = true, onChanged: ((String) -> Void)? = nil,
                      onSubmitted: ((String) -> Void)? = nil) -> Widget {
        SizedBox(height: 46, child: FluentTextBox(controller: controller, placeholderText: placeholder,
            onChanged: onChanged, onSubmitted: onSubmitted, enabled: enabled, style: text(17),
            padding: EdgeInsets(horizontal: 12, vertical: 11), obscureText: obscure,
            decoration: BoxDecoration(color: white, border: Border.all(color: line), borderRadius: BorderRadius.circular(6)),
            focusedDecoration: BoxDecoration(color: white, border: Border.all(color: blue), borderRadius: BorderRadius.circular(6)),
            showFocusRing: false, autofocus: autofocus))
    }
}
