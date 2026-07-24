import AVKit
import Combine
import Foundation

/// Plays the source video for finding trim points. Exposes the current
/// playhead so the Editor can offer "set start/end = playhead".
@MainActor
final class SourcePlayer: ObservableObject {
    let player = AVPlayer()
    @Published var currentTime: Double = 0

    private var timeObserver: Any?
    private var loadedURL: URL?

    func load(_ url: URL) {
        guard url != loadedURL else { return }
        loadedURL = url
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
        if timeObserver == nil {
            let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
            timeObserver = player.addPeriodicTimeObserver(
                forInterval: interval, queue: .main
            ) { [weak self] time in
                let secs = time.seconds
                guard secs.isFinite else { return }
                // The observer is delivered on the main queue, so we are on the
                // main actor's executor; assert it to touch @Published state.
                MainActor.assumeIsolated { self?.currentTime = secs }
            }
        }
    }

    func seek(_ seconds: Double) {
        player.seek(
            to: CMTime(seconds: max(0, seconds), preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero
        )
    }

    deinit {
        if let obs = timeObserver { player.removeTimeObserver(obs) }
    }
}

/// Loops a short rendered preview clip (5–8s) so the layout/style read is easy.
@MainActor
final class LoopingPlayer: ObservableObject {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    func play(_ url: URL) {
        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = false
        player.play()
    }

    func clear() {
        player.pause()
        looper = nil
        player.removeAllItems()
    }
}
