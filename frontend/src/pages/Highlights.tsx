import { useEffect, useState } from "react";
import {
  DndContext,
  DragEndEvent,
  PointerSensor,
  useSensor,
  useSensors,
} from "@dnd-kit/core";
import {
  SortableContext,
  arrayMove,
  verticalListSortingStrategy,
} from "@dnd-kit/sortable";
import { api, Candidate, Job, Media, pollJob, Preset, Registry } from "../api";
import { CandidateCard } from "../components/CandidateCard";

type Phase = "idle" | "transcribing" | "detecting";

export function Highlights({ mediaId }: { mediaId: number }) {
  const [media, setMedia] = useState<Media | null>(null);
  const [presets, setPresets] = useState<Preset[]>([]);
  const [layouts, setLayouts] = useState<Registry[]>([]);
  const [styles, setStyles] = useState<Registry[]>([]);
  const [hasKey, setHasKey] = useState(true);

  const [transcriptStatus, setTranscriptStatus] = useState<string>("none");
  const [preset, setPreset] = useState("viral");
  const [phase, setPhase] = useState<Phase>("idle");
  const [progress, setProgress] = useState(0);

  const [candidates, setCandidates] = useState<Candidate[]>([]);
  const [runId, setRunId] = useState<number | null>(null);
  const [err, setErr] = useState<string | null>(null);

  const [layout, setLayout] = useState("vertical_blur");
  const [style, setStyle] = useState("clean");
  const [compileJob, setCompileJob] = useState<Job | null>(null);
  const [compiling, setCompiling] = useState(false);

  const sensors = useSensors(useSensor(PointerSensor, { activationConstraint: { distance: 5 } }));

  useEffect(() => {
    api.getMedia(mediaId).then(setMedia);
    api.presets().then(setPresets);
    api.layouts().then(setLayouts);
    api.styles().then(setStyles);
    api.health().then((h) => setHasKey(h.anthropic_key));
    api
      .getTranscript(mediaId)
      .then((t) => setTranscriptStatus(t.status))
      .catch(() => setTranscriptStatus("none"));
  }, [mediaId]);

  const transcribe = async () => {
    setErr(null);
    setPhase("transcribing");
    try {
      const r = await api.transcribe(mediaId);
      if (r.job_id === null) {
        setTranscriptStatus("done");
      } else {
        await pollJob(r.job_id, (j) => setProgress(j.progress));
        const t = await api.getTranscript(mediaId);
        setTranscriptStatus(t.status);
        if (t.status === "error") setErr(t.error ?? "transcription failed");
      }
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setPhase("idle");
    }
  };

  const detect = async () => {
    setErr(null);
    setPhase("detecting");
    setCandidates([]);
    setCompileJob(null);
    try {
      const { job_id, run_id } = await api.detect(mediaId, preset);
      setRunId(run_id);
      const done = await pollJob(job_id, (j) => setProgress(j.progress));
      if (done.status === "error") {
        setErr(done.error ?? "detection failed");
      } else {
        setCandidates(await api.candidates(run_id));
      }
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setPhase("idle");
    }
  };

  const onDragEnd = (e: DragEndEvent) => {
    const { active, over } = e;
    if (!over || active.id === over.id) return;
    const oldIndex = candidates.findIndex((c) => c.id === active.id);
    const newIndex = candidates.findIndex((c) => c.id === over.id);
    const reordered = arrayMove(candidates, oldIndex, newIndex);
    setCandidates(reordered);
    reordered.forEach((c, i) => {
      if (c.order_index !== i) api.patchCandidate(c.id, { order_index: i });
    });
  };

  const updateCandidate = (c: Candidate) =>
    setCandidates((prev) => prev.map((x) => (x.id === c.id ? c : x)));

  const accepted = candidates.filter((c) => c.status === "accepted");

  const compile = async (quality: "preview" | "final") => {
    if (runId === null) return;
    setErr(null);
    setCompiling(true);
    setCompileJob(null);
    try {
      const { job_id } = await api.compile({ run_id: runId, layout, style, quality });
      const done = await pollJob(job_id, (j) => setCompileJob(j));
      if (done.status === "error") setErr(done.error ?? "compile failed");
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setCompiling(false);
    }
  };

  if (!media) return <div className="text-gray-400">Loading…</div>;

  return (
    <div className="grid grid-cols-1 lg:grid-cols-[1fr_340px] gap-6">
      <div className="space-y-4">
        <div className="bg-white/5 border border-white/10 rounded-xl p-4 space-y-3">
          <div className="flex items-center gap-3 flex-wrap">
            <span className="text-sm text-gray-400">
              Transcript:{" "}
              <span
                className={
                  transcriptStatus === "done"
                    ? "text-emerald-400"
                    : "text-amber-400"
                }
              >
                {transcriptStatus}
              </span>
            </span>
            {transcriptStatus !== "done" && (
              <button
                onClick={transcribe}
                disabled={phase !== "idle"}
                className="px-3 py-1.5 bg-blue-600 rounded-md text-sm font-medium disabled:opacity-50"
              >
                {phase === "transcribing"
                  ? "Transcribing… (first run downloads the model)"
                  : "Transcribe"}
              </button>
            )}
          </div>

          {transcriptStatus === "done" && (
            <div className="flex items-center gap-2 flex-wrap">
              <select
                value={preset}
                onChange={(e) => setPreset(e.target.value)}
                className="bg-black/40 border border-white/15 rounded-md px-3 py-1.5 text-sm"
              >
                {presets.map((p) => (
                  <option key={p.id} value={p.id}>
                    {p.name}
                  </option>
                ))}
              </select>
              <button
                onClick={detect}
                disabled={phase !== "idle" || !hasKey}
                className="px-4 py-1.5 bg-blue-600 rounded-md text-sm font-medium disabled:opacity-50"
              >
                {phase === "detecting" ? "Finding highlights…" : "Find highlights"}
              </button>
              {!hasKey && (
                <span className="text-xs text-amber-400">
                  Set ANTHROPIC_API_KEY to enable detection
                </span>
              )}
            </div>
          )}
          {phase !== "idle" && (
            <div className="h-1.5 bg-white/10 rounded overflow-hidden">
              <div
                className="h-full bg-blue-500 transition-all"
                style={{ width: `${Math.round(progress * 100)}%` }}
              />
            </div>
          )}
          {err && <div className="text-red-400 text-sm">{err}</div>}
        </div>

        {candidates.length > 0 && (
          <div className="text-sm text-gray-400">
            {candidates.length} candidates · {accepted.length} accepted · drag to
            reorder the final sequence
          </div>
        )}

        <DndContext sensors={sensors} onDragEnd={onDragEnd}>
          <SortableContext
            items={candidates.map((c) => c.id)}
            strategy={verticalListSortingStrategy}
          >
            <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
              {candidates.map((c) => (
                <CandidateCard
                  key={c.id}
                  mediaId={mediaId}
                  cand={c}
                  duration={media.duration}
                  onChange={updateCandidate}
                />
              ))}
            </div>
          </SortableContext>
        </DndContext>
      </div>

      {/* Compile rail */}
      <div className="space-y-4">
        <div className="bg-white/5 border border-white/10 rounded-xl p-4 space-y-3 sticky top-20">
          <h3 className="font-semibold">Compile</h3>
          <p className="text-xs text-gray-400">
            {accepted.length} accepted clip{accepted.length === 1 ? "" : "s"} · one
            layout + style locked across the whole compilation.
          </p>
          <label className="block text-xs text-gray-400">Layout</label>
          <select
            value={layout}
            onChange={(e) => setLayout(e.target.value)}
            className="w-full bg-black/40 border border-white/15 rounded-md px-3 py-1.5 text-sm"
          >
            {layouts.map((l) => (
              <option key={l.id} value={l.id}>
                {l.name}
              </option>
            ))}
          </select>
          <label className="block text-xs text-gray-400">Style</label>
          <select
            value={style}
            onChange={(e) => setStyle(e.target.value)}
            className="w-full bg-black/40 border border-white/15 rounded-md px-3 py-1.5 text-sm"
          >
            {styles.map((s) => (
              <option key={s.id} value={s.id}>
                {s.name}
              </option>
            ))}
          </select>
          <div className="flex gap-2">
            <button
              onClick={() => compile("preview")}
              disabled={compiling || accepted.length === 0}
              className="flex-1 py-2 bg-blue-600 rounded-md text-sm font-medium disabled:opacity-50"
            >
              Preview
            </button>
            <button
              onClick={() => compile("final")}
              disabled={compiling || accepted.length === 0}
              className="flex-1 py-2 bg-emerald-600 rounded-md text-sm font-medium disabled:opacity-50"
            >
              Compile final
            </button>
          </div>

          {compileJob && compileJob.status === "running" && (
            <div className="text-sm text-gray-400">
              Compiling… {Math.round((compileJob.progress ?? 0) * 100)}%
            </div>
          )}
          {compileJob?.status === "done" && (
            <div className="space-y-2">
              <video
                key={compileJob.id}
                src={`/api/renders/${compileJob.id}/file`}
                controls
                className="w-full rounded-md bg-black max-h-[45vh]"
              />
              <a
                href={`/api/renders/${compileJob.id}/file`}
                download
                className="block text-center py-2 bg-emerald-600/20 border border-emerald-500/40 rounded-md text-sm font-medium text-emerald-300"
              >
                ↓ Download compilation
              </a>
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
