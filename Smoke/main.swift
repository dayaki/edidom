import Foundation

// Headless exercise of the native render pipeline: probe → export a few
// layout×style combos → re-probe the outputs → render a still. Verifies the
// AVFoundation + Core Image path actually produces valid video, without a GUI.

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write(Data("usage: edidom-smoke <input> <outDir>\n".utf8))
    exit(2)
}
let src = URL(fileURLWithPath: args[1])
let outDir = URL(fileURLWithPath: args[2])

func fmt(_ d: Double) -> String { String(format: "%.2f", d) }

Task {
    do {
        let media = try await MediaProbe.probe(url: src)
        print("probe: \(media.width)x\(media.height) dur=\(fmt(media.duration)) vcodec=\(media.videoCodec) audio=\(media.hasAudio)")

        let combos = [("vertical_blur", "warm"), ("square", "punch"), ("original", "mono"), ("vertical_crop", "branded")]
        for (lid, sid) in combos {
            let out = outDir.appendingPathComponent("smoke-\(lid)-\(sid).mp4")
            try await VideoRenderer.export(
                source: src, start: 1, end: 4,
                layout: Registries.layout(lid), style: Registries.style(sid),
                quality: .final, to: out, onProgress: { _ in }
            )
            let p = try await MediaProbe.probe(url: out)
            print("export \(lid)×\(sid) -> \(p.width)x\(p.height) dur=\(fmt(p.duration)) audio=\(p.hasAudio)")
        }

        let still = try await StillRenderer.still(
            source: src, time: 2,
            layout: Registries.layout("vertical_blur"), style: Registries.style("warm")
        )
        print("still: \(Int(still.size.width))x\(Int(still.size.height))")

        // Compilation: two ranges concatenated through one layout/style.
        let compOut = outDir.appendingPathComponent("smoke-compilation.mp4")
        try await VideoRenderer.render(
            source: src, ranges: [(0.5, 2.5), (3.5, 5.0)],
            layout: Registries.layout("vertical_blur"), style: Registries.style("clean"),
            quality: .final, to: compOut, onProgress: { _ in }
        )
        let cp = try await MediaProbe.probe(url: compOut)
        print("compile (2 clips, expect ~3.5s) -> \(cp.width)x\(cp.height) dur=\(fmt(cp.duration)) audio=\(cp.hasAudio)")

        // Optional transcription pass: `edidom-smoke <in> <out> --transcribe <speechFile>`
        if args.count >= 5, args[3] == "--transcribe" {
            let speech = URL(fileURLWithPath: args[4])
            print("transcribing \(speech.lastPathComponent)…")
            let segs = try await Transcription.transcribe(url: speech) { _ in }
            print("transcript: \(segs.count) segments")
            for s in segs.prefix(6) {
                print("  [\(s.idx)] \(fmt(s.start))-\(fmt(s.end)): \(s.text.prefix(60))")
            }
        }
        print("OK")
    } catch {
        print("FAIL: \(error)")
        exit(1)
    }
    CFRunLoopStop(CFRunLoopGetMain())
}
CFRunLoopRun()
