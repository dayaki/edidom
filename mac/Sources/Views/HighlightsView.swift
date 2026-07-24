import SwiftUI

/// Placeholder for workflow B (transcribe → detect → review → compile).
/// The native redefinition of this flow comes after the Clip Editor.
struct HighlightsView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Highlights")
                .font(.title2).bold()
            Text("Native transcription (SpeechAnalyzer), Claude detection,\ncandidate review and compilation land here next.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
