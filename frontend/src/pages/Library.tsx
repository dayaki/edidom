import { useEffect, useRef, useState } from "react";
import { api, fmtTime, Media } from "../api";

export function Library({
  onEdit,
  onHighlights,
}: {
  onEdit: (id: number) => void;
  onHighlights: (id: number) => void;
}) {
  const [media, setMedia] = useState<Media[]>([]);
  const [path, setPath] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const fileRef = useRef<HTMLInputElement>(null);

  const refresh = () => api.listMedia().then(setMedia).catch(() => {});
  useEffect(() => {
    refresh();
  }, []);

  const register = async () => {
    if (!path.trim()) return;
    setBusy(true);
    setErr(null);
    try {
      await api.registerMedia(path.trim());
      setPath("");
      await refresh();
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setBusy(false);
    }
  };

  const upload = async (f: File) => {
    setBusy(true);
    setErr(null);
    try {
      await api.uploadMedia(f);
      await refresh();
    } catch (e) {
      setErr((e as Error).message);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-6">
      <div className="bg-white/5 rounded-xl p-5 border border-white/10">
        <h2 className="font-semibold mb-3">Add media</h2>
        <div className="flex gap-2 flex-wrap">
          <input
            value={path}
            onChange={(e) => setPath(e.target.value)}
            onKeyDown={(e) => e.key === "Enter" && register()}
            placeholder="/absolute/path/to/video.mp4"
            className="flex-1 min-w-[280px] bg-black/40 border border-white/15 rounded-md px-3 py-2 text-sm"
          />
          <button
            onClick={register}
            disabled={busy}
            className="px-4 py-2 bg-blue-600 rounded-md text-sm font-medium disabled:opacity-50"
          >
            Register in place
          </button>
          <button
            onClick={() => fileRef.current?.click()}
            disabled={busy}
            className="px-4 py-2 bg-white/10 rounded-md text-sm font-medium disabled:opacity-50"
          >
            Upload file
          </button>
          <input
            ref={fileRef}
            type="file"
            accept="video/*,.mkv"
            hidden
            onChange={(e) => e.target.files?.[0] && upload(e.target.files[0])}
          />
        </div>
        {err && <div className="text-red-400 text-sm mt-2">{err}</div>}
        <p className="text-xs text-gray-500 mt-2">
          Register-in-place references the file where it lives. Upload copies it in.
        </p>
      </div>

      <div>
        <h2 className="font-semibold mb-3">
          Library <span className="text-gray-500">({media.length})</span>
        </h2>
        {media.length === 0 && (
          <p className="text-gray-500 text-sm">No media yet.</p>
        )}
        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
          {media.map((m) => (
            <div
              key={m.id}
              className="bg-white/5 border border-white/10 rounded-xl overflow-hidden"
            >
              <div className="aspect-video bg-black">
                <video
                  src={`/api/media/${m.id}/file`}
                  className="w-full h-full object-contain"
                  preload="metadata"
                  muted
                />
              </div>
              <div className="p-3 space-y-2">
                <div className="font-medium truncate text-sm" title={m.original_name}>
                  {m.original_name}
                </div>
                <div className="text-xs text-gray-400 flex flex-wrap gap-x-3 gap-y-1">
                  <span>{fmtTime(m.duration)}</span>
                  <span>
                    {m.width}×{m.height}
                  </span>
                  <span>{m.video_codec}</span>
                  <span
                    className={
                      m.playability.startsWith("proxy")
                        ? "text-amber-400"
                        : "text-emerald-400"
                    }
                  >
                    {m.playability}
                  </span>
                </div>
                <div className="flex gap-2 pt-1">
                  <button
                    onClick={() => onEdit(m.id)}
                    className="flex-1 px-3 py-1.5 bg-blue-600 rounded-md text-xs font-medium"
                  >
                    Edit clip
                  </button>
                  <button
                    onClick={() => onHighlights(m.id)}
                    className="flex-1 px-3 py-1.5 bg-white/10 rounded-md text-xs font-medium"
                  >
                    Find highlights
                  </button>
                </div>
              </div>
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
