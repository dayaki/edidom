import { useState } from "react";
import { Library } from "./pages/Library";
import { Editor } from "./pages/Editor";
import { Highlights } from "./pages/Highlights";

type View = "library" | "editor" | "highlights";

export default function App() {
  const [view, setView] = useState<View>("library");
  const [mediaId, setMediaId] = useState<number | null>(null);

  const openEditor = (id: number) => {
    setMediaId(id);
    setView("editor");
  };
  const openHighlights = (id: number) => {
    setMediaId(id);
    setView("highlights");
  };

  const tab = (v: View, label: string, disabled = false) => (
    <button
      onClick={() => !disabled && setView(v)}
      disabled={disabled}
      className={`px-4 py-2 rounded-md text-sm font-medium transition ${
        view === v
          ? "bg-blue-600 text-white"
          : disabled
            ? "text-gray-600 cursor-not-allowed"
            : "text-gray-300 hover:bg-white/10"
      }`}
    >
      {label}
    </button>
  );

  return (
    <div className="min-h-full flex flex-col">
      <header className="border-b border-white/10 px-6 py-3 flex items-center gap-4 sticky top-0 bg-[#0b0d12]/95 backdrop-blur z-10">
        <div className="text-lg font-semibold tracking-tight">
          edi<span className="text-blue-400">dom</span>
        </div>
        <nav className="flex gap-1">
          {tab("library", "Library")}
          {tab("editor", "Clip Editor", mediaId === null)}
          {tab("highlights", "Highlights", mediaId === null)}
        </nav>
      </header>

      <main className="flex-1 p-6 max-w-[1400px] w-full mx-auto">
        {view === "library" && (
          <Library onEdit={openEditor} onHighlights={openHighlights} />
        )}
        {view === "editor" && mediaId !== null && <Editor mediaId={mediaId} />}
        {view === "highlights" && mediaId !== null && (
          <Highlights mediaId={mediaId} />
        )}
      </main>
    </div>
  );
}
