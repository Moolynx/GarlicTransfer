import SwiftUI
import UIKit

// The design rules. Every page takes its colours, corners and button heights from here.

/// Colours that mean something. Gold is the accent of the theme: the main button, and
/// what is picked, edited or shared.
enum Tone {
    /// Needs attention.
    static let orange = both(0xFFB04D, 0xA34F00)
    /// Deleting or losing something, Stop, Disconnect from PS5, and points below zero.
    static let red = both(0xFF6961, 0xC0281E)
    /// Done.
    static let green = both(0x5BD67A, 0x1D7A36)
    /// Behind the white words of a red button.
    static let redButton = Color(code: 0xB0453B)

    /// Light pages need darker colours, or small words cannot be read on them.
    private static func both(_ dark: ColourCode, _ light: ColourCode) -> Color {
        let dark = UIColor(Color(code: dark)), light = UIColor(Color(code: light))
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? light : dark })
    }
}

/// How round something is. Buttons are always capsules.
enum Corner {
    /// Covers and small fields.
    static let small: CGFloat = 9
    /// Rows and answers.
    static let row: CGFloat = 14
    /// Cards and windows.
    static let card: CGFloat = 22
}

/// How high a button is.
enum ButtonHeight {
    /// Inside a row.
    static let row: CGFloat = 36
    static let normal: CGFloat = 46
    /// The main button of a window.
    static let main: CGFloat = 50
}
