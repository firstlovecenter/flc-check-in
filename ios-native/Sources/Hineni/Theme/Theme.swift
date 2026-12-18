#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Design tokens matching `src/design-tokens.css` and `DESIGN-new.md`.
enum HineniTheme {
    // Brand
    static let brandPink = Color(red: 1.0, green: 66.0 / 255.0, blue: 102.0 / 255.0) // #FF4266
    static let brandPinkPressed = Color(red: 230.0 / 255.0, green: 45.0 / 255.0, blue: 82.0 / 255.0)

    // Surfaces (adaptive light / dark)
    static let background = dynamicColor(
        light: (0.933, 0.945, 0.961), // #EEF1F5
        dark: (0.059, 0.067, 0.078)   // #0F1114
    )
    static let card = dynamicColor(
        light: (0.980, 0.984, 0.992), // #FAFBFD
        dark: (0.086, 0.098, 0.118)   // #16191E
    )
    static let secondarySurface = dynamicColor(
        light: (0.929, 0.937, 0.949),
        dark: (0.145, 0.157, 0.176)
    )
    static let border = dynamicColor(
        light: (0.875, 0.890, 0.910),
        dark: (0.165, 0.180, 0.200)
    )

    // Text
    static let foreground = dynamicColor(
        light: (0.086, 0.094, 0.114),
        dark: (0.949, 0.957, 0.969)
    )
    static let mutedForeground = dynamicColor(
        light: (0.416, 0.459, 0.525),
        dark: (0.576, 0.616, 0.667)
    )

    // Binary Attendance Semantics
    static let present = dynamicColor(
        light: (0.133, 0.773, 0.369), // #22C55E
        dark: (0.220, 0.788, 0.427)
    )
    static let absent = dynamicColor(
        light: (0.937, 0.267, 0.267), // #EF4444
        dark: (0.871, 0.239, 0.239)
    )
    static let warning = dynamicColor(
        light: (0.961, 0.620, 0.043), // #F59E0B
        dark: (0.953, 0.678, 0.149)
    )

    // Scope Accents
    static let accentMembers = Color(red: 0.149, green: 0.651, blue: 0.604)
    static let accentChurches = Color(red: 0.435, green: 0.259, blue: 0.757)
    static let accentMaps = Color(red: 0.047, green: 0.541, blue: 0.796)

    static let cornerRadius: CGFloat = 14
    static let pillRadius: CGFloat = 999

    private static func dynamicColor(
        light: (Double, Double, Double),
        dark: (Double, Double, Double)
    ) -> Color {
        #if canImport(UIKit)
        return Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1.0)
        })
        #else
        return Color(red: light.0, green: light.1, blue: light.2)
        #endif
    }
}
#endif
