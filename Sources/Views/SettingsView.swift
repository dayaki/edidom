import SwiftUI

/// Standard macOS Settings (⌘,) — the Anthropic API key (stored in the
/// Keychain) and the detection model. Needed for the Highlights detection step.
struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @State private var keyInput = ""

    var body: some View {
        Form {
            Section("Anthropic API") {
                if settings.hasAPIKey {
                    Label("API key stored in your Keychain", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Button("Remove key") { settings.setAPIKey("") }
                } else {
                    SecureField("sk-ant-…", text: $keyInput)
                    Button("Save key") {
                        settings.setAPIKey(keyInput)
                        keyInput = ""
                    }
                    .disabled(keyInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    Text("Used only for highlight detection. Stored in the login Keychain, never on disk in the clear.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Detection model") {
                TextField("Model id", text: $settings.model)
                Text("e.g. claude-opus-4-8 or claude-sonnet-5")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .padding(20)
    }
}
