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
                    Text("No media yet. Register a file above to get started.")
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(app.media) { media in
                        MediaCard(media: media) { open(media) }
                    }
                }
            }
            .padding(20)
        }
        .navigationTitle("Library")
        .task { await app.refreshMedia() }
    }

    private var addMedia: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("/absolute/path/to/video.mp4", text: $path)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(register)
                    Button("Choose…", action: chooseFile)
                    Button("Register", action: register)
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || path.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Register-in-place references the file where it lives — nothing is copied.")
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
        panel.allowedContentTypes = [.movie, .video, .audiovisualContent]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
            register()
        }
    }

    private func register() {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        busy = true
        error = nil
        Task {
            do {
                _ = try await app.api.registerMedia(path: trimmed)
                path = ""
                await app.refreshMedia()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AsyncImage(
                url: app.api.stillURL(
                    mediaId: media.id,
                    t: min(1.0, max(0.0, media.duration / 2)),
                    layout: "original",
                    style: "clean"
                )
            ) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary)
                default:
                    ProgressView()
                }
            }
            .frame(height: 130)
            .frame(maxWidth: .infinity)
            .background(Color.black)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(media.original_name)
                .font(.subheadline).bold()
                .lineLimit(1)
                .help(media.original_name)

            HStack(spacing: 8) {
                Text(Timecode.format(media.duration))
                Text("\(media.width)×\(media.height)")
                Text(media.video_codec)
                Text(media.playability)
                    .foregroundStyle(media.playability.hasPrefix("proxy") ? .orange : .green)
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
    }
}
