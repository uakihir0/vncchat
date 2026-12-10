import SwiftUI

/// Prompts for a user name and password when the server requires them.
struct CredentialsSheet: View {
    let serverName: String
    let message: String?
    let canSave: Bool
    let initialUsername: String
    let onSubmit: (_ username: String, _ password: String, _ save: Bool) -> Void
    let onCancel: () -> Void

    @State private var username = ""
    @State private var password = ""
    @State private var save = true
    @FocusState private var focused: Field?

    enum Field { case username, password }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 44, weight: .semibold))
                            .foregroundStyle(.tint)
                            .symbolEffect(.pulse)
                        Text("Sign in to \(serverName)")
                            .font(.title3.bold())
                        if let message {
                            Text(message)
                                .font(.callout)
                                .foregroundStyle(.red)
                        }
                        Text("Leave the user name empty for VNC password authentication. macOS Screen Sharing needs your Mac account name and password.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                Section {
                    TextField("User name (optional)", text: $username)
                        .textContentType(.username)
                        .focused($focused, equals: .username)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focused, equals: .password)
                        .onSubmit(submit)
                    if canSave {
                        Toggle("Save password in Keychain", isOn: $save)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Authentication")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel, action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect", action: submit)
                        .buttonStyle(.glassProminent)
                        .disabled(password.isEmpty)
                }
            }
        }
        .onAppear {
            username = initialUsername
            focused = .password
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 420)
        #endif
    }

    private func submit() {
        guard !password.isEmpty else { return }
        onSubmit(username, password, save && canSave)
    }
}
