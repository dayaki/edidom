import { useEffect, useRef, useState } from "react";
import { api, fmtTime, Job, Media, pollJob, Registry } from "../api";
import { TrimBar } from "../components/TrimBar";

export function Editor({ mediaId }: { mediaId: number }) {
  const [media, setMedia] = useState<Media | null>(null);
  const [layouts, setLayouts] = useState<Registry[]>([]);
  const [styles, setStyles] = useState<Registry[]>([]);
  const [start, setStart] = useState(0);
  const [end, setEnd] = useState(10);
  const [cur, setCur] = useState(0);
  const [layout, setLayout] = useState("vertical_blur");
  const [style, setStyle] = useState("clean");
  const [stillT, setStillT] = useState(0);

  const [previewJob, setPreviewJob] = useState<Job | null>(null);
  const [finalJob, setFinalJob] = useState<Job | null>(null);
  const [rendering, setRendering] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  const videoRef = useRef<HTMLVideoElement>(null);

  useEffect(() => {
    api.getMedia(mediaId).then((m) => {
      setMedia(m);
      const e = Math.min(m.duration, 10);
      setStart(0);
      setEnd(e);
      setStillT(e / 2);
    });
    api.layouts().then(setLayouts);
    api.styles().then(setStyles);
  }, [mediaId]);

  // Debounce the still-preview timestamp to the trim midpoint.
  useEffect(() => {
    const mid = (start + end) / 2;
    const t = setTimeout(() => setStillT(mid), 250);
    return () => clearTimeout(t);
  }, [start, end]);

  // Minimum selectable clip length (seconds); keeps start < end everywhere.
  const MIN_CLIP = 0.1;

  const runRender = async (quality: "preview" | "final") => {
    if (!media) return;
    if (end - start < MIN_CLIP) {
      setErr("Select a clip: the out point must be after the in point.");
      return;
    }
    setErr(null);
    setRendering(true);
    if (quality === "preview") {
      setPreviewJob(null);
      setFinalJob(null);
    }
    try {
      const { job_id } = await api.createRender({
        media_id: mediaId,
        start,
        end,
        layout,
        style,
        quality,
      });
      const done = await pollJob(job_id, (j) =>
        quality === "preview" ? setPreviewJob(j) : setFinalJob(j),
      );
      if (done.status === "error") setErr(done.error ?? "render failed");
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setRendering(false);
    }
  };

  if (!media) return <div className="text-gray-400">Loading…</div>;

  const stillUrl = (lay: string, sty: string) =>
    `/api/media/${mediaId}/still?t=${stillT.toFixed(2)}&layout=${lay}&style=${sty}`;

  return (
    <div className="grid grid-cols-1 lg:grid-cols-[1fr_360px] gap-6">
      <div className="space-y-4">
        <div className="bg-black rounded-xl overflow-hidden border border-white/10">
          <video
            ref={videoRef}
            src={`/api/media/${mediaId}/file`}
            controls
            className="w-full max-h-[46vh] bg-black"
            onTimeUpdate={(e) => setCur(e.currentTarget.currentTime)}
          />
        </div>

        <TrimBar
          mediaId={mediaId}
          duration={media.duration}
          start={start}
          end={end}
          current={cur}
          onChange={(s, e) => {
            setStart(s);
            setEnd(e);
          }}
          onSeek={(t) => {
            if (videoRef.current) videoRef.current.currentTime = t;
            setCur(t);
          }}
        />

        <div className="flex gap-2 text-xs">
          <button
            onClick={() => {
              if (videoRef.current) videoRef.current.currentTime = start;
            }}
            className="px-3 py-1.5 bg-white/10 rounded-md"
          >
            ⇤ Go to in
          </button>
          <button
            onClick={() => {
              // Set the in point; if it lands past the out point, open a fresh
              // window forward so the selection never inverts.
              const s = Math.max(0, Math.min(cur, media.duration - MIN_CLIP));
              setStart(s);
              if (end <= s) setEnd(Math.min(media.duration, s + 10));
            }}
            className="px-3 py-1.5 bg-white/10 rounded-md"
          >
            Set in = playhead
          </button>
          <button
            onClick={() => {
              // Set the out point; if it lands before the in point, pull the in
              // point back so the selection stays valid.
              const e = Math.min(media.duration, Math.max(cur, MIN_CLIP));
              setEnd(e);
              if (start >= e) setStart(Math.max(0, e - 10));
            }}
            className="px-3 py-1.5 bg-white/10 rounded-md"
          >
            Set out = playhead
          </button>
        </div>

        {/* Combo previews */}
        <div className="space-y-4">
          <div>
            <div className="text-sm font-medium mb-2">
              Layout <span className="text-gray-500">· {style} applied</span>
            </div>
            <div className="grid grid-cols-4 gap-2">
              {layouts.map((l) => (
                <button
                  key={l.id}
                  onClick={() => setLayout(l.id)}
                  className={`rounded-lg overflow-hidden border-2 transition ${
                    layout === l.id ? "border-blue-400" : "border-transparent"
                  }`}
                  title={l.description}
                >
                  <img
                    src={stillUrl(l.id, style)}
                    className="w-full h-24 object-contain bg-black"
                  />
                  <div className="text-[11px] py-1 bg-white/5">{l.name}</div>
                </button>
              ))}
            </div>
          </div>
          <div>
            <div className="text-sm font-medium mb-2">
              Style <span className="text-gray-500">· {layout} applied</span>
            </div>
            <div className="grid grid-cols-5 gap-2">
              {styles.map((s) => (
                <button
                  key={s.id}
                  onClick={() => setStyle(s.id)}
                  className={`rounded-lg overflow-hidden border-2 transition ${
                    style === s.id ? "border-blue-400" : "border-transparent"
                  }`}
                  title={s.description}
                >
                  <img
                    src={stillUrl(layout, s.id)}
                    className="w-full h-24 object-contain bg-black"
                  />
                  <div className="text-[11px] py-1 bg-white/5">{s.name}</div>
                </button>
              ))}
            </div>
          </div>
        </div>
      </div>

      {/* Right rail: render */}
      <div className="space-y-4">
        <div className="bg-white/5 border border-white/10 rounded-xl p-4 space-y-3">
          <h3 className="font-semibold">Render</h3>
          <div className="text-xs text-gray-400 font-mono">
            {fmtTime(start)} → {fmtTime(end)} ({fmtTime(end - start)}) ·{" "}
            {layout} × {style}
          </div>
          <button
            onClick={() => runRender("preview")}
            disabled={rendering}
            className="w-full py-2 bg-blue-600 rounded-md text-sm font-medium disabled:opacity-50"
          >
            {rendering && previewJob && previewJob.status === "running"
              ? `Rendering… ${Math.round((previewJob.progress ?? 0) * 100)}%`
              : "Fast preview"}
          </button>
          {err && <div className="text-red-400 text-sm">{err}</div>}

          {previewJob?.status === "done" && (
            <div className="space-y-2">
              <video
                key={previewJob.id}
                src={`/api/renders/${previewJob.id}/file`}
                controls
                autoPlay
                loop
                className="w-full rounded-md bg-black max-h-[40vh]"
              />
              <div className="flex gap-2">
                <button
                  onClick={() => runRender("final")}
                  disabled={rendering}
                  className="flex-1 py-2 bg-emerald-600 rounded-md text-sm font-medium disabled:opacity-50"
                >
                  Save full quality
                </button>
                <button
                  onClick={() => setPreviewJob(null)}
                  className="px-3 py-2 bg-white/10 rounded-md text-sm"
                >
                  Discard
                </button>
              </div>
            </div>
          )}

          {finalJob && finalJob.status === "running" && (
            <div className="text-sm text-gray-400">
              Final render… {Math.round((finalJob.progress ?? 0) * 100)}%
            </div>
          )}
          {finalJob?.status === "done" && (
            <a
              href={`/api/renders/${finalJob.id}/file`}
              download
              className="block text-center py-2 bg-emerald-600/20 border border-emerald-500/40 rounded-md text-sm font-medium text-emerald-300"
            >
              ↓ Download full-quality clip
            </a>
          )}
        </div>
      </div>
    </div>
  );
}
