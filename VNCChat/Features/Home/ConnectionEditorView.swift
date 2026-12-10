import RFB
import SwiftData
import SwiftUI

/// Creates or edits a saved connection.
struct ConnectionEditorView: View {
    enum Mode: Identifiable {
        case new(host: String = "", name: String = "", bonjourName: String? = nil, bonjourDomain: String? = nil, username: String = "")
        case edit(ConnectionProfile)

        var id: String {
            switch self {
            case .new(let host, let name, let bonjour, _, _): "new-\(host)-\(name)-\(bonjour ?? "")"
            case .edit(let profile): profile.id.uuidString
            }
        }
    }

    let mode: Mode
    var onSave: (ConnectionProfile) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var name = ""
    @State private var host = ""
    @State private var port = 5900
    @State private var bonjourName: String?
    @State private var bonjourDomain: String?
    @State private var username = ""
    @State private var password = ""
    @State private var quality = StreamQuality.lossless
    @State private var shared = true
    @State private var viewOnly = false
    @State private var colorIndex = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("Studio Mac"))
                    if let bonjourName {
                        LabeledContent("Bonjour", value: bonjourName)
                        Button("Use Host Name Instead", role: .destructive) { self.bonjourName = nil }
                    }
                    TextField("Host", text: $host, prompt: Text(bonjourName == nil ? "192.168.1.20 or mac.local" : "Optional"))
                        .autocorrectionDisabled()
                        .textContentType(.URL)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                    TextField("Port", value: $port, format: .number.grouping(.never))
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                } header: {
                    Text("Server")
                } footer: {
                    if let problem = validationMessage {
                        Text(problem).foregroundStyle(.red)
                    } else {
                        Text("You can also type host:port, or host:1 for VNC display 1.")
                    }
                }
                Section {
                    TextField("User name", text: $username, prompt: Text("Optional"))
                        .textContentType(.username)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Password", text: $password, prompt: Text("Stored in Keychain"))
                        .textContentType(.password)
                } header: {
                    Text("Authentication")
                } footer: {
                    Text("For macOS Screen Sharing, enter the Mac's account name and password. For other VNC servers, leave the user name empty.")
                }
                Section("Display") {
                    Picker("Quality", selection: $quality) {
                        Text("Lossless").tag(StreamQuality.lossless)
                        Text("Balanced").tag(StreamQuality.balanced)
                        Text("Low Bandwidth").tag(StreamQuality.lowBandwidth)
                    }
                    Toggle("Share with other viewers", isOn: $shared)
                    Toggle("View only", isOn: $viewOnly)
                    Picker("Color", selection: $colorIndex) {
                        ForEach(ConnectionProfile.palette.indices, id: \.self) { index in
                            Label(ConnectionProfile.palette[index], systemImage: "circle.fill")
                                .foregroundStyle(Color.profileColor(index))
                                .tag(index)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle(isNew ? "New Connection" : "Edit Connection")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .buttonStyle(.glassProminent)
                        .disabled(!isValid)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
        .onAppear(perform: load)
    }

    private var isNew: Bool {
        if case .new = mode { true } else { false }
    }

    /// Explains why Save is disabled, once the user has typed something.
    private var validationMessage: String? {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        if trimmed.contains(" ") { return "Host names can't contain spaces." }
        let (_, parsedPort) = Self.parse(host: trimmed, defaultPort: port)
        if !(1...65535).contains(parsedPort) { return "Ports must be between 1 and 65535." }
        return nil
    }

    private var isValid: Bool {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty || bonjourName != nil, !trimmed.contains(" ") else { return false }
        let (_, parsedPort) = Self.parse(host: trimmed, defaultPort: port)
        return (1...65535).contains(parsedPort)
    }

    private func load() {
        switch mode {
        case .new(let host, let name, let bonjour, let domain, let user):
            self.host = host
            self.username = user
            self.name = name
            self.bonjourName = bonjour
            self.bonjourDomain = domain
            self.colorIndex = Int.random(in: 0..<ConnectionProfile.palette.count)
        case .edit(let profile):
            name = profile.name
            host = profile.host
            port = profile.port
            bonjourName = profile.bonjourName
            bonjourDomain = profile.bonjourDomain
            username = profile.username
            password = CredentialStore.password(for: profile.id) ?? ""
            quality = profile.quality
            shared = profile.shared
            viewOnly = profile.viewOnly
            colorIndex = profile.colorIndex
        }
    }

    private func save() {
        let profile: ConnectionProfile
        switch mode {
        case .new:
            profile = ConnectionProfile(name: name, host: host)
            modelContext.insert(profile)
        case .edit(let existing):
            profile = existing
        }
        let (parsedHost, parsedPort) = Self.parse(host: host.trimmingCharacters(in: .whitespaces), defaultPort: port)
        profile.name = name.trimmingCharacters(in: .whitespaces)
        profile.host = parsedHost
        profile.port = parsedPort
        profile.bonjourName = bonjourName
        profile.bonjourDomain = bonjourName == nil ? nil : bonjourDomain
        profile.username = username
        profile.quality = quality
        profile.shared = shared
        profile.viewOnly = viewOnly
        profile.colorIndex = colorIndex
        CredentialStore.setPassword(password, for: profile.id)
        try? modelContext.save()
        onSave(profile)
        dismiss()
    }

    /// Accepts "host", "host:port", "vnc://host:port" and VNC display numbers ("host:1" → 5901).
    static func parse(host input: String, defaultPort: Int) -> (String, Int) {
        var value = input
        if let range = value.range(of: "://") { value = String(value[range.upperBound...]) }
        if value.hasSuffix("/") { value.removeLast() }
        if value.hasPrefix("[") , let end = value.firstIndex(of: "]") {
            // IPv6 literal, optionally followed by :port.
            let address = String(value[value.index(after: value.startIndex)..<end])
            let rest = value[value.index(after: end)...]
            if rest.hasPrefix(":"), let port = Int(rest.dropFirst()) { return (address, port) }
            return (address, defaultPort)
        }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2, let number = Int(parts[1]) {
            let port = number < 100 ? 5900 + number : number
            return (String(parts[0]), port)
        }
        return (value, defaultPort)
    }
}
