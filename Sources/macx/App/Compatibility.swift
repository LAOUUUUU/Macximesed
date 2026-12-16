import AppKit
import SwiftUI

// The app runs on macOS 13. Newer calls it wants go through here, so each version check is in one place.

extension View {
    /// No focus ring (macOS 14; 13 draws its own).
    @ViewBuilder func noFocusRing() -> some View {
        if #available(macOS 14, *) { focusEffectDisabled() } else { self }
    }
}

extension NSApplication {
    /// Comes to the front, for a window the user just asked for.
    func bringForward() {
        if #available(macOS 14, *) { activate() } else { activate(ignoringOtherApps: true) }
    }
}
