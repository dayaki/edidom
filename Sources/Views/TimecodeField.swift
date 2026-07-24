import SwiftUI

/// A text field that reads/writes a duration in seconds using timecode
/// notation (`MM:SS` or `HH:MM:SS`). Commits on Return or when focus leaves,
/// clamping into `0...maxSeconds`; reformats the text to the canonical form.
struct TimecodeField: View {
    let title: String
    @Binding var seconds: Double
    let maxSeconds: Double

    @State private var text: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("0:00", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
                .frame(width: 120)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commit() }
                }
                .onAppear { text = Timecode.format(seconds) }
                .onChange(of: seconds) { _, newValue in
                    if !focused { text = Timecode.format(newValue) }
                }
        }
    }

    private func commit() {
        if let parsed = Timecode.parse(text) {
            seconds = min(max(0, parsed), maxSeconds)
        }
        text = Timecode.format(seconds)
    }
}
