import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var app: AppState
    var onOpen: () -> Void

    @State private var path = ""
    @State private var busy = false
    @State private var error: String?

    private let columns = [GridItem(.adaptive(minimum: 250), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                addMedia
                if let error {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
                Text("Library — \(app.media.count) item\(app.media.count == 1 ? "" : "s")")
                    .font(.headline)
                if app.media.isEmpty {
                    Text("No media yet. Add a video above to get started.")
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(app.media) { media in
                        MediaCard(media: media, onEdit: { open(media) }, onRemove: { app.remove(media) })
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("Library")
    }

    private var addMedia: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("/absolute/path/to/video.mp4", text: $path)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { register(URL(fileURLWithPath: path.trimmingCharacters(in: .whitespaces))) }
                    Button("Choose…", action: chooseFile)
                    Button("Add", action: { register(URL(fileURLWithPath: path.trimmingCharacters(in: .whitespaces))) })
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || path.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Files are referenced where they live (register-in-place). Supported: mp4/mov (H.264/HEVC/ProRes).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        } label: {
            Label("Add media", systemImage: "plus.rectangle.on.folder")
        }
    }

    private func open(_ media: Media) {
        app.selectedMedia = media
        onOpen()
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            register(url)
        }
    }

    private func register(_ url: URL) {
        guard !url.path.isEmpty else { return }
        busy = true
        error = nil
        Task {
            do {
                _ = try await app.register(url: url)
                path = ""
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

private struct MediaCard: View {
    @EnvironmentObject var app: AppState
    let media: Media
    var onEdit: () -> Void
    var onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StillImageView(
                media: media,
                time: min(1.0, max(0.0, media.duration / 2)),
                layout: Registries.layout("original"),
                style: Registries.style("clean"),
                maxDim: 480
            )
            .frame(height: 130)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(media.originalName)
                .font(.subheadline).bold()
                .lineLimit(1)
                .help(media.originalName)

            HStack(spacing: 8) {
                Text(Timecode.format(media.duration))
                Text("\(media.width)×\(media.height)")
                Text(media.videoCodec)
                if !media.hasAudio { Text("no audio").foregroundStyle(.orange) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Button(action: onEdit) {
                Text("Edit clip").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
        .contextMenu {
            Button("Remove from library", role: .destructive, action: onRemove)
        }
    }
}
