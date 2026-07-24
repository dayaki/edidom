export interface Media {
  id: number;
  original_name: string;
  playability: string;
  duration: number;
  width: number;
  height: number;
  fps: number;
  video_codec: string;
  audio_codec: string;
  container: string;
  has_audio: boolean;
  created_at: string;
}

export interface Registry {
  id: string;
  name: string;
  description: string;
}

export interface Preset extends Registry {
  min_seconds: number;
  max_seconds: number;
}

export interface Job {
  id: number;
  kind: string;
  status: string;
  progress: number;
  output_path: string | null;
  error: string | null;
  params: Record<string, unknown>;
}

export interface Candidate {
  id: number;
  run_id: number;
  start: number;
  end: number;
  score: number;
  title: string;
  reason: string;
  status: "pending" | "accepted" | "rejected";
  order_index: number;
}

async function req<T>(url: string, opts?: RequestInit): Promise<T> {
  const res = await fetch(url, {
    headers: { "Content-Type": "application/json" },
    ...opts,
  });
  if (!res.ok) {
    let detail = res.statusText;
    try {
      detail = (await res.json()).detail ?? detail;
    } catch {
      /* ignore */
    }
    throw new Error(detail);
  }
  return res.json();
}

export const api = {
  health: () => req<{ ok: boolean; anthropic_key: boolean }>("/api/health"),

  listMedia: () => req<Media[]>("/api/media"),
  getMedia: (id: number) => req<Media>(`/api/media/${id}`),
  registerMedia: (path: string) =>
    req<Media>("/api/media/register", {
      method: "POST",
      body: JSON.stringify({ path }),
    }),
  uploadMedia: async (file: File) => {
    const fd = new FormData();
    fd.append("file", file);
    const res = await fetch("/api/media/upload", { method: "POST", body: fd });
    if (!res.ok) throw new Error((await res.json()).detail ?? "upload failed");
    return (await res.json()) as Media;
  },
  buildProxy: (id: number) =>
    req<{ job_id: number | null }>(`/api/media/${id}/proxy`, { method: "POST" }),

  layouts: () => req<Registry[]>("/api/layouts"),
  styles: () => req<Registry[]>("/api/styles"),
  presets: () => req<Preset[]>("/api/presets"),

  createRender: (body: {
    media_id: number;
    start: number;
    end: number;
    layout: string;
    style: string;
    quality: "preview" | "final";
  }) =>
    req<{ job_id: number; width: number; height: number }>("/api/renders", {
      method: "POST",
      body: JSON.stringify(body),
    }),

  getJob: (id: number) => req<Job>(`/api/jobs/${id}`),
  cancelJob: (id: number) =>
    req<{ ok: boolean }>(`/api/jobs/${id}/cancel`, { method: "POST" }),

  transcribe: (mediaId: number) =>
    req<{ job_id: number | null; transcript_id: number; status: string }>(
      `/api/media/${mediaId}/transcribe`,
      { method: "POST" },
    ),
  getTranscript: (mediaId: number) =>
    req<{ id: number; status: string; segments: unknown[]; error: string | null }>(
      `/api/media/${mediaId}/transcript`,
    ),
  detect: (mediaId: number, preset: string) =>
    req<{ job_id: number; run_id: number }>(`/api/media/${mediaId}/detect`, {
      method: "POST",
      body: JSON.stringify({ preset }),
    }),
  getRun: (runId: number) =>
    req<{ id: number; status: string; error: string | null }>(`/api/runs/${runId}`),
  candidates: (runId: number) =>
    req<Candidate[]>(`/api/runs/${runId}/candidates`),
  patchCandidate: (
    id: number,
    patch: Partial<Pick<Candidate, "status" | "start" | "end" | "order_index">>,
  ) =>
    req<Candidate>(`/api/candidates/${id}`, {
      method: "PATCH",
      body: JSON.stringify(patch),
    }),
  compile: (body: {
    run_id: number;
    layout: string;
    style: string;
    quality: "preview" | "final";
  }) =>
    req<{ job_id: number; compilation_id: number; clips: number }>(
      "/api/compilations",
      { method: "POST", body: JSON.stringify(body) },
    ),
};

export const fmtTime = (s: number) => {
  if (!isFinite(s)) return "0:00";
  const m = Math.floor(s / 60);
  const sec = Math.floor(s % 60);
  return `${m}:${sec.toString().padStart(2, "0")}`;
};

export async function pollJob(
  id: number,
  onProgress?: (j: Job) => void,
): Promise<Job> {
  for (;;) {
    const j = await api.getJob(id);
    onProgress?.(j);
    if (["done", "error", "cancelled"].includes(j.status)) return j;
    await new Promise((r) => setTimeout(r, 400));
  }
}
