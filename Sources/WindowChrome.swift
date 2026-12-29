#if os(macOS)
import AppKit

/// Hides every window bar while a video plays, so fullscreen is picture only.
enum WindowChrome {
    private static var window: NSWindow? {
        NSApp.keyWindow ?? NSApp.windows.first
    }

    static func hideBars() {
        guard let window = window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.toolbar?.isVisible = false
    }

    static func showBars() {
        guard let window = window else { return }
        window.titleVisibility = .hidden
        window.toolbar?.isVisible = true
    }

    static func toggleFullScreen() {
        window?.toggleFullScreen(nil)
    }
}
#endif
