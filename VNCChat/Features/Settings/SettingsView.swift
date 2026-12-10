import SwiftUI

/// App preferences (a sheet on iOS, the Settings window on macOS).
struct SettingsView: View {
    @AppStorage(SettingsKey.touchMode) private var touchMode = TouchInputMode.direct.rawValue
    @AppStorage(SettingsKey.naturalScrolling) private var naturalScrolling = true
    @AppStorage(SettingsKey.showRemoteCursor) private var showRemoteCursor = true
    @AppStorage(SettingsKey.clipboardSync) private var clipboardSync = true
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
                Toggle("Show Remote Cursor", isOn: $showRemoteCursor)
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
        .navigationTitle("Settings")
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        #else
        .frame(width: 460, height: 420)
        #endif
    }
}
