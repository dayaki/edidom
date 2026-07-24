import { useEffect, useRef, useState } from "react";
import { useSortable } from "@dnd-kit/sortable";
import { CSS } from "@dnd-kit/utilities";
import { api, Candidate, fmtTime } from "../api";

function ClipPlayer({
  mediaId,
  start,
  end,
}: {
  mediaId: number;
  start: number;
  end: number;
}) {
  const ref = useRef<HTMLVideoElement>(null);
  const [playing, setPlaying] = useState(false);

  useEffect(() => {
    if (ref.current) ref.current.currentTime = start;
  }, [start, end]);

  const toggle = () => {
    const v = ref.current;
    if (!v) return;
    if (v.paused) {
      if (v.currentTime < start || v.currentTime >= end) v.currentTime = start;
      v.play();
    } else {
      v.pause();
    }
  };

  return (
    <div className="relative bg-black rounded-md overflow-hidden">
      <video
        ref={ref}
        src={`/api/media/${mediaId}/file`}
        className="w-full max-h-56 object-contain bg-black"
        onLoadedMetadata={(e) => (e.currentTarget.currentTime = start)}
        onPlay={() => setPlaying(true)}
        onPause={() => setPlaying(false)}
        onTimeUpdate={(e) => {
          const v = e.currentTarget;
          if (v.currentTime >= end) {
            v.pause();
            v.currentTime = start;
          }
        }}
      />
      <button
        onClick={toggle}
        className="absolute bottom-2 left-2 px-3 py-1 bg-black/70 rounded-md text-xs"
      >
        {playing ? "❚❚ Pause" : "▶ Play clip"}
      </button>
    </div>
  );
}

export function CandidateCard({
  mediaId,
  cand,
  duration,
  onChange,
}: {
  mediaId: number;
  cand: Candidate;
  duration: number;
  onChange: (c: Candidate) => void;
}) {
  const { attributes, listeners, setNodeRef, transform, transition, isDragging } =
    useSortable({ id: cand.id });

  const patch = async (
    p: Partial<Pick<Candidate, "status" | "start" | "end" | "order_index">>,
  ) => {
    const updated = await api.patchCandidate(cand.id, p);
    onChange(updated);
  };

  const nudge = (field: "start" | "end", delta: number) => {
    const val = Math.max(
      0,
      Math.min(duration, (field === "start" ? cand.start : cand.end) + delta),
    );
    if (field === "start" && val >= cand.end - 0.1) return;
    if (field === "end" && val <= cand.start + 0.1) return;
    patch({ [field]: val } as any);
  };

  const border =
    cand.status === "accepted"
      ? "border-emerald-500/60"
      : cand.status === "rejected"
        ? "border-red-500/30 opacity-60"
        : "border-white/10";

  return (
    <div
      ref={setNodeRef}
      style={{ transform: CSS.Transform.toString(transform), transition }}
      className={`bg-white/5 border-2 ${border} rounded-xl p-3 space-y-2 ${
        isDragging ? "z-10 shadow-xl" : ""
      }`}
    >
      <div className="flex items-start gap-2">
        <button
          {...attributes}
          {...listeners}
          className="cursor-grab text-gray-500 hover:text-gray-300 px-1 pt-0.5"
          title="Drag to reorder"
        >
          ⠿
        </button>
        <div className="flex-1 min-w-0">
          <div className="font-medium text-sm truncate">{cand.title || "Clip"}</div>
          <div className="text-xs text-gray-400">{cand.reason}</div>
        </div>
        <div className="text-xs font-mono px-2 py-0.5 rounded bg-blue-500/20 text-blue-300 shrink-0">
          {Math.round(cand.score * 100)}
        </div>
      </div>

      <ClipPlayer mediaId={mediaId} start={cand.start} end={cand.end} />

      <div className="flex items-center justify-between text-xs font-mono text-gray-400">
        <div className="flex items-center gap-1">
          <button onClick={() => nudge("start", -1)} className="px-1.5 py-0.5 bg-white/10 rounded">
            −1
          </button>
          <button onClick={() => nudge("start", -0.5)} className="px-1.5 py-0.5 bg-white/10 rounded">
            −½
          </button>
          <span className="w-10 text-center">{fmtTime(cand.start)}</span>
          <button onClick={() => nudge("start", 0.5)} className="px-1.5 py-0.5 bg-white/10 rounded">
            +½
          </button>
          <button onClick={() => nudge("start", 1)} className="px-1.5 py-0.5 bg-white/10 rounded">
            +1
          </button>
        </div>
        <span className="text-blue-300">{fmtTime(cand.end - cand.start)}</span>
        <div className="flex items-center gap-1">
          <button onClick={() => nudge("end", -1)} className="px-1.5 py-0.5 bg-white/10 rounded">
            −1
          </button>
          <button onClick={() => nudge("end", -0.5)} className="px-1.5 py-0.5 bg-white/10 rounded">
            −½
          </button>
          <span className="w-10 text-center">{fmtTime(cand.end)}</span>
          <button onClick={() => nudge("end", 0.5)} className="px-1.5 py-0.5 bg-white/10 rounded">
            +½
          </button>
          <button onClick={() => nudge("end", 1)} className="px-1.5 py-0.5 bg-white/10 rounded">
            +1
          </button>
        </div>
      </div>

      <div className="flex gap-2">
        <button
          onClick={() => patch({ status: "accepted" })}
          className={`flex-1 py-1.5 rounded-md text-xs font-medium ${
            cand.status === "accepted" ? "bg-emerald-600" : "bg-white/10"
          }`}
        >
          Accept
        </button>
        <button
          onClick={() => patch({ status: "rejected" })}
          className={`flex-1 py-1.5 rounded-md text-xs font-medium ${
            cand.status === "rejected" ? "bg-red-600" : "bg-white/10"
          }`}
        >
          Reject
        </button>
      </div>
    </div>
  );
}
