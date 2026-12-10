import Foundation
import SwiftUI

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
    static let voiceAutoSend = "voice.autoSend"
    /// Empty = follow the system language.
    static let voiceLocale = "voice.locale"
    static let appearance = "app.appearance"
}

/// App-wide light / dark preference.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
