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
        print("OK")
    } catch {
        print("FAIL: \(error)")
        exit(1)
    }
    CFRunLoopStop(CFRunLoopGetMain())
}
CFRunLoopRun()
