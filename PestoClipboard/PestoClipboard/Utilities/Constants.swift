import Carbon
import CoreGraphics
import Foundation

enum Constants {
    // MARK: - Clipboard History

    /// Default maximum number of clipboard items to store
    static let defaultHistoryLimit = 500

    /// Range for history limit setting in preferences
    static let historyLimitRange = 50...5000

    /// Step size for history limit stepper
    static let historyLimitStep = 50

    // MARK: - Clipboard Monitoring

    /// Interval between clipboard checks (in seconds)
    static let clipboardPollInterval: TimeInterval = 0.5

    // MARK: - Images

    /// Legacy default maximum thumbnail dimension in pixels
    static let thumbnailMaxSize: CGFloat = 128

    /// High-DPI Retina card thumbnail dimension for Paste visual cards
    static let cardThumbnailMaxSize: CGFloat = 560

    /// JPEG compression quality for thumbnails
    static let thumbnailCompressionQuality: CGFloat = 0.7

    // MARK: - Paste Bottom Drawer Layout

    /// Default height of the bottom slide-up Paste drawer
    static let defaultDrawerHeight: CGFloat = 306

    /// Minimum resizable height of the drawer (enters Compact Mode below threshold)
    static let minDrawerHeight: CGFloat = 196

    /// Maximum resizable height of the drawer
    static let maxDrawerHeight: CGFloat = 460

    /// Height below which cards automatically switch to Compact Mode
    static let compactModeHeightThreshold: CGFloat = 236

    /// Inset from left/right screen edges for the floating bottom shelf
    static let drawerHorizontalInset: CGFloat = 12

    /// Inset from bottom screen edge for the floating bottom shelf
    static let drawerBottomInset: CGFloat = 10

    /// Standard Paste card width in points
    static let standardCardWidth: CGFloat = 216

    /// Compact Mode Paste card width in points
    static let compactCardWidth: CGFloat = 184

    // MARK: - Key Codes

    /// Virtual key code for Delete (Backspace)
    static let deleteKeyCode: UInt16 = 51

    /// Virtual key code for Forward Delete
    static let forwardDeleteKeyCode: UInt16 = 117

    /// Virtual key code for Spacebar (Quick Look preview)
    static let spaceKeyCode: UInt16 = 49

    /// Virtual key code for 'V' (used for paste simulation)
    static let vKeyCode: CGKeyCode = 0x09

    // MARK: - Timing

    /// Delay before simulating paste (seconds) - allows panel to dismiss and focus to return
    static let pasteSimulationDelay: TimeInterval = 0.15

    /// Standard animation duration for UI transitions
    static let animationDuration: TimeInterval = 0.18
}
