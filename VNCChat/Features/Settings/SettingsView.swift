import SwiftUI

/// App preferences (a sheet on iOS, the Settings window on macOS).
struct SettingsView: View {
    @AppStorage(SettingsKey.touchMode) private var touchMode = TouchInputMode.direct.rawValue
    @AppStorage(SettingsKey.naturalScrolling) private var naturalScrolling = true
    @AppStorage(SettingsKey.showRemoteCursor) private var showRemoteCursor = true
    @AppStorage(SettingsKey.clipboardSync) private var clipboardSync = true
    @AppStorage(SettingsKey.aiUsePrivateCloud) private var usePrivateCloud = false
    @AppStorage(SettingsKey.aiConfirmActions) private var confirmActions = false
    @AppStorage(SettingsKey.aiMaxSteps) private var maxSteps = 20
    @AppStorage(SettingsKey.aiIncludeScreen) private var includeScreen = true
    @AppStorage(SettingsKey.sessionLayout) private var layout = SessionLayoutPreference.automatic.rawValue
    @AppStorage(SettingsKey.keyBarWithHardwareKeyboard) private var keyBarWithHardwareKeyboard = false
    @AppStorage(SettingsKey.voiceAutoSend) private var voiceAutoSend = false
    @AppStorage(SettingsKey.voiceLocale) private var voiceLocale = ""
    @AppStorage(SettingsKey.appearance) private var appearance = AppAppearance.system.rawValue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Input") {
                #if os(iOS)
                Picker("Touch Mode", selection: $touchMode) {
                    ForEach(TouchInputMode.allCases) { mode in
                        Text(mode.title).tag(mode.rawValue)
                    }
                }
                #endif
                Toggle("Natural Scrolling", isOn: $naturalScrolling)
                #if os(iOS)
                Toggle("Key Bar with Hardware Keyboard", isOn: $keyBarWithHardwareKeyboard)
                #endif
                Toggle("Show Remote Cursor", isOn: $showRemoteCursor)
            }
            Section {
                Picker("Model", selection: $usePrivateCloud) {
                    Text("On Device").tag(false)
                    Text("Private Cloud Compute").tag(true)
                }
                Toggle("Ask Before Every Action", isOn: $confirmActions)
                Stepper("Step Limit: \(maxSteps)", value: $maxSteps, in: 5...50, step: 5)
                Toggle("Attach Screen to Questions", isOn: $includeScreen)
            } header: {
                Text("Assistant")
            } footer: {
                Text("On-device Apple Intelligence keeps screenshots on this device. Private Cloud Compute uses a larger model on Apple servers that never store your data. Risky actions such as deleting, buying or sending always ask first, and passwords must be typed by you.")
            }
            Section {
                Picker("Language", selection: $voiceLocale) {
                    Text("Automatic").tag("")
                    Text("English").tag("en-US")
                    Text("日本語").tag("ja-JP")
                }
                Toggle("Send After Speaking", isOn: $voiceAutoSend)
            } header: {
                Text("Dictation")
            } footer: {
                Text("Tap the microphone in the assistant (⇧⌘D) and speak. Speech is transcribed on this device; dictation stops by itself when you pause.")
            }
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
            }
            Section("Session") {
                Picker("Layout", selection: $layout) {
                    ForEach(SessionLayoutPreference.allCases) { option in
                        Label(option.title, systemImage: option.symbol).tag(option.rawValue)
                    }
                }
            }
            Section {
                Toggle("Sync Clipboard", isOn: $clipboardSync)
            } header: {
                Text("Clipboard")
            } footer: {
                Text("Copies text from the remote computer to this device automatically.")
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                Link(destination: URL(string: "https://github.com/uakihir0/vncchat")!) {
                    Label("Source Code", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Settings")
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        #else
        .frame(width: 480, height: 640)
        #endif
    }
}
