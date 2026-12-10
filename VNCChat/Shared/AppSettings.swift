import Foundation

/// How touches on the remote screen are interpreted on iOS.
enum TouchInputMode: String, CaseIterable, Identifiable {
    /// The remote pointer jumps to where you touch.
    case direct
    /// Drag anywhere to move the pointer relatively, tap to click.
    case trackpad

    var id: String { rawValue }

    var title: String {
        switch self {
        case .direct: "Direct Touch"
        case .trackpad: "Trackpad"
        }
    }
}

/// `@AppStorage` keys shared across the app.
enum SettingsKey {
    static let touchMode = "input.touchMode"
    static let naturalScrolling = "input.naturalScrolling"
    static let showRemoteCursor = "input.showRemoteCursor"
    static let clipboardSync = "clipboard.sync"
    static let aiIncludeScreen = "ai.includeScreen"
    static let aiConfirmActions = "ai.confirmActions"
    static let aiMaxSteps = "ai.maxSteps"
    static let aiUsePrivateCloud = "ai.usePrivateCloud"
    static let sessionLayout = "session.layout"
    static let aiMode = "ai.mode"
    static let keyBarWithHardwareKeyboard = "input.keyBarWithHardwareKeyboard"
}
