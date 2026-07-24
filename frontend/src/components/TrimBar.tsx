import { useCallback, useRef } from "react";
import { fmtTime } from "../api";

export function TrimBar({
  mediaId,
  duration,
  start,
  end,
  current,
  onChange,
  onSeek,
}: {
  mediaId: number;
  duration: number;
  start: number;
  end: number;
  current: number;
  onChange: (start: number, end: number) => void;
  onSeek: (t: number) => void;
}) {
  const barRef = useRef<HTMLDivElement>(null);
  const drag = useRef<null | "start" | "end" | "seek">(null);

  const pctToTime = useCallback(
    (clientX: number) => {
      const el = barRef.current;
      if (!el) return 0;
      const r = el.getBoundingClientRect();
      const p = Math.max(0, Math.min(1, (clientX - r.left) / r.width));
      return p * duration;
    },
    [duration],
  );

  const onPointerDown = (which: "start" | "end" | "seek") => (e: React.PointerEvent) => {
    e.preventDefault();
    // A handle press must NOT fall through to the bar's "seek" handler, or the
    // drag gets reinterpreted as a scrub and the handle never moves.
    if (which !== "seek") e.stopPropagation();
    (e.target as HTMLElement).setPointerCapture?.(e.pointerId);
    drag.current = which;
    if (which === "seek") onSeek(pctToTime(e.clientX));
  };

  const onPointerMove = (e: React.PointerEvent) => {
    if (!drag.current) return;
    const t = pctToTime(e.clientX);
    if (drag.current === "start") {
      onChange(Math.min(t, end - 0.1), end);
    } else if (drag.current === "end") {
      onChange(start, Math.max(t, start + 0.1));
    } else {
      onSeek(t);
    }
  };

  const onPointerUp = (e: React.PointerEvent) => {
    (e.target as HTMLElement).releasePointerCapture?.(e.pointerId);
    drag.current = null;
  };

  const pct = (t: number) => `${(t / duration) * 100}%`;

  return (
    <div className="select-none">
      <div
        ref={barRef}
        className="relative h-[90px] rounded-md overflow-hidden bg-black border border-white/10 cursor-pointer touch-none"
        style={{
          backgroundImage: `url(/api/media/${mediaId}/filmstrip?n=48)`,
          backgroundSize: "cover",
          backgroundPosition: "center",
        }}
        onPointerDown={onPointerDown("seek")}
        onPointerMove={onPointerMove}
        onPointerUp={onPointerUp}
      >
        {/* dimmed outside selection */}
        <div
          className="absolute inset-y-0 left-0 bg-black/65"
          style={{ width: pct(start) }}
        />
        <div
          className="absolute inset-y-0 right-0 bg-black/65"
          style={{ width: `${100 - (end / duration) * 100}%` }}
        />
        {/* selection border */}
        <div
          className="absolute inset-y-0 border-2 border-blue-400 pointer-events-none"
          style={{ left: pct(start), width: pct(end - start) }}
        />
        {/* handles */}
        <div
          className="absolute inset-y-0 w-3 -ml-1.5 bg-blue-400 cursor-ew-resize rounded-sm"
          style={{ left: pct(start) }}
          onPointerDown={onPointerDown("start")}
          onPointerMove={onPointerMove}
          onPointerUp={onPointerUp}
        />
        <div
          className="absolute inset-y-0 w-3 -ml-1.5 bg-blue-400 cursor-ew-resize rounded-sm"
          style={{ left: pct(end) }}
          onPointerDown={onPointerDown("end")}
          onPointerMove={onPointerMove}
          onPointerUp={onPointerUp}
        />
        {/* playhead */}
        <div
          className="absolute inset-y-0 w-0.5 bg-white pointer-events-none"
          style={{ left: pct(current) }}
        />
      </div>
      <div className="flex justify-between text-xs text-gray-400 mt-1.5 font-mono">
        <span>in {fmtTime(start)}</span>
        <span className="text-blue-300">{fmtTime(end - start)}</span>
        <span>out {fmtTime(end)}</span>
      </div>
    </div>
  );
}
