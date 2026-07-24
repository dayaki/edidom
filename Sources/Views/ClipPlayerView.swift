import AVKit
import SwiftUI

/// Plays a source video clamped to [start, end] — no rendering needed for
/// candidate review (mirrors the web player's clamped playback).
@MainActor
final class ClipPlayer: ObservableObject {
    let avPlayer = AVPlayer()
    private var observer: Any?
    private var start = 0.0
    private var end = 0.0
    private var loadedURL: URL?

    func configure(url: URL, start: Double, end: Double) {
        self.start = start
        self.end = end
        if url != loadedURL {
            loadedURL = url
            avPlayer.replaceCurrentItem(with: AVPlayerItem(url: url))
        }
        if observer == nil {
            observer = avPlayer.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main
            ) { [weak self] time in
                guard let self else { return }
                MainActor.assumeIsolated {
                    if time.seconds >= self.end {
                        self.avPlayer.pause()
                        self.seekToStart()
                    }
                }
            }
        }
        seekToStart()
    }

    func update(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    func seekToStart() {
        avPlayer.seek(
            to: CMTime(seconds: max(0, start), preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero
        )
    }

    func playFromStart() {
        seekToStart()
        avPlayer.play()
    }

    deinit {
        if let observer { avPlayer.removeTimeObserver(observer) }
    }
}

struct ClipPlayerView: View {
    let url: URL
    let start: Double
    let end: Double

    @StateObject private var player = ClipPlayer()

    var body: some View {
        VideoPlayer(player: player.avPlayer)
            .onAppear { player.configure(url: url, start: start, end: end) }
            .onChange(of: start) { _, s in player.update(start: s, end: end); player.seekToStart() }
            .onChange(of: end) { _, e in player.update(start: start, end: e) }
            .overlay(alignment: .bottomLeading) {
                Button { player.playFromStart() } label: {
                    Image(systemName: "play.fill")
                        .padding(6)
                        .background(.black.opacity(0.6), in: Circle())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .padding(8)
            }
    }
}
