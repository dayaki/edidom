import AVFoundation
import CoreMedia
import Foundation
import Speech

/// On-device transcription via macOS 26's SpeechAnalyzer / SpeechTranscriber
/// (replaces mlx-whisper). Produces timestamped segments for detection.
enum Transcription {
    struct TranscriptionError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    @MainActor
    static func transcribe(
        url: URL,
        onProgress: @escaping (Double) -> Void
    ) async throws -> [TranscriptSegment] {
        let locale = try await resolveLocale()
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange]
        )
        try await ensureModelInstalled(for: transcriber, locale: locale)

        let analyzer = SpeechAnalyzer(modules: [transcriber])

        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0

        // Collect results concurrently with feeding.
        let resultsTask = Task { () -> [TranscriptSegment] in
            var segs: [TranscriptSegment] = []
            var idx = 0
            for try await result in transcriber.results {
                let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let start = result.range.start.seconds
                let end = (result.range.start + result.range.duration).seconds
                segs.append(TranscriptSegment(idx: idx, start: start, end: end, text: text))
                idx += 1
                if duration > 0 { onProgress(min(1, end / duration)) }
            }
            return segs
        }

        try await feed(url: url, analyzer: analyzer, modules: [transcriber])
        let segments = try await resultsTask.value
        onProgress(1.0)
        return segments
    }

    // MARK: Locale + model

    private static func bcp47(_ locale: Locale) -> String { locale.identifier(.bcp47) }

    private static func resolveLocale() async throws -> Locale {
        let supported = await SpeechTranscriber.supportedLocales
        let preferred = [Locale.current, Locale(identifier: "en-US"), Locale(identifier: "en_GB")]
        for p in preferred where supported.contains(where: { bcp47($0) == bcp47(p) }) {
            return p
        }
        if let first = supported.first { return first }
        throw TranscriptionError(message: "No supported transcription locale is available on this Mac.")
    }

    private static func ensureModelInstalled(for transcriber: SpeechTranscriber, locale target: Locale) async throws {
        let installed = await SpeechTranscriber.installedLocales
        if installed.contains(where: { bcp47($0) == bcp47(target) }) { return }

        _ = try? await AssetInventory.reserve(locale: target)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else {
            throw TranscriptionError(message: "The speech model for \(bcp47(target)) is unavailable.")
        }
        try await request.downloadAndInstall()
    }

    // MARK: Audio feeding (video or audio file → AnalyzerInput stream)

    private static func feed(
        url: URL, analyzer: SpeechAnalyzer, modules: [any SpeechModule]
    ) async throws {
        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw TranscriptionError(message: "Could not determine a compatible audio format.")
        }

        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw TranscriptionError(message: "This file has no audio track to transcribe.")
        }

        let reader = try AVAssetReader(asset: asset)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? TranscriptionError(message: "Could not read the audio track.")
        }

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let feeder = Task.detached {
            var converter: AVAudioConverter?
            while let sample = output.copyNextSampleBuffer() {
                guard let pcm = makePCMBuffer(from: sample) else { continue }
                if converter == nil {
                    converter = AVAudioConverter(from: pcm.format, to: analyzerFormat)
                }
                if let converter, let converted = convert(pcm, using: converter, to: analyzerFormat) {
                    continuation.yield(AnalyzerInput(buffer: converted))
                }
            }
            continuation.finish()
        }

        if let last = try await analyzer.analyzeSequence(stream) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        }
        _ = await feeder.value
    }

    private static func makePCMBuffer(from sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard
            let fmtDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
            let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fmtDesc)
        else { return nil }
        var asbd = asbdPtr.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frames > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else {
            return nil
        }
        pcm.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: pcm.mutableAudioBufferList
        )
        return status == noErr ? pcm : nil
    }

    private static func convert(
        _ input: AVAudioPCMBuffer, using converter: AVAudioConverter, to format: AVAudioFormat
    ) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount(Double(input.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, statusPtr in
            if fed { statusPtr.pointee = .noDataNow; return nil }
            fed = true
            statusPtr.pointee = .haveData
            return input
        }
        return err == nil ? out : nil
    }
}
