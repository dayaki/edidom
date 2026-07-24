import SwiftUI

/// Placeholder for workflow B (transcribe → detect → review → compile).
/// The native redefinition of this flow comes after the Clip Editor.
struct HighlightsView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Highlights")
                .font(.title2).bold()
            Text("Transcription, Claude detection, candidate review and\ncompilation land here next — after the Clip Editor redesign.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if !app.anthropicKey {
                Label("ANTHROPIC_API_KEY not set on the backend", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
