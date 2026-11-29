import AppKit
import SwiftUI

// Fixed white in Light mode on every SDK (raw `windowBackgroundColor` renders
// gray in CI builds on the macOS 15 SDK — see docs/BUILD-NOTES.md); the native
// adaptive system color in Dark mode, where exact hue consistency doesn't apply.

extension NSColor {
    static let appWindowBackground = NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .windowBackgroundColor
            : .white
    })

    static let appTextBackground = NSColor(name: nil, dynamicProvider: { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .textBackgroundColor
            : .white
    })
}

extension Color {
    static let appWindowBackground = Color(nsColor: .appWindowBackground)
    static let appTextBackground = Color(nsColor: .appTextBackground)
}
