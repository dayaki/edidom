"""The filter-fragment composition contract — the heart of edidom's rendering.

Layouts and styles are data-driven (YAML in backend/layouts, backend/styles).
Each is compiled to a piece of an ffmpeg filter graph. Composition order:

    [src] --layout--> [L0] --style filters--> --watermark--> format,setsar --> [out]

Contract:
  * A layout YAML has `aspect` ({w,h} fixed, or "source") and a `graph` template
    that consumes label [IN] and produces [OUT], using {W}/{H} placeholders for
    the layout's target dimensions. Only ONE layout is ever active per render, so
    the layout's internal labels (bg/fg/...) need no namespacing.
  * A style YAML has an optional linear `filters` string and optional `watermark`
    (text drawn via drawtext).

Because stills, previews, finals and compilation clips ALL build their video
filtergraph here, a still preview is pixel-faithful to the eventual render.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from functools import lru_cache
from pathlib import Path
from typing import Any

import yaml

from .. import config
from . import watermark as watermark_mod

# --- Registry loading ------------------------------------------------------


@dataclass
class Layout:
    id: str
    name: str
    description: str
    aspect: Any  # {"w": int, "h": int} or "source"
    graph: str
    raw: dict = field(default_factory=dict)


@dataclass
class Style:
    id: str
    name: str
    description: str
    filters: str = ""
    watermark: dict | None = None
    raw: dict = field(default_factory=dict)


def _load_yaml_dir(directory: Path) -> list[dict]:
    items = []
    if not directory.exists():
        return items
    for p in sorted(directory.glob("*.yaml")) + sorted(directory.glob("*.yml")):
        with open(p) as f:
            data = yaml.safe_load(f) or {}
        data.setdefault("id", p.stem)
        items.append(data)
    return items


@lru_cache(maxsize=1)
def load_layouts() -> dict[str, Layout]:
    out: dict[str, Layout] = {}
    for d in _load_yaml_dir(config.LAYOUTS_DIR):
        out[d["id"]] = Layout(
            id=d["id"],
            name=d.get("name", d["id"]),
            description=d.get("description", ""),
            aspect=d.get("aspect", "source"),
            graph=d["graph"],
            raw=d,
        )
    return out


@lru_cache(maxsize=1)
def load_styles() -> dict[str, Style]:
    out: dict[str, Style] = {}
    for d in _load_yaml_dir(config.STYLES_DIR):
        out[d["id"]] = Style(
            id=d["id"],
            name=d.get("name", d["id"]),
            description=d.get("description", ""),
            filters=d.get("filters", "") or "",
            watermark=d.get("watermark"),
            raw=d,
        )
    return out


def get_layout(layout_id: str) -> Layout:
    layouts = load_layouts()
    if layout_id not in layouts:
        raise KeyError(f"Unknown layout: {layout_id}")
    return layouts[layout_id]


def get_style(style_id: str) -> Style:
    styles = load_styles()
    if style_id not in styles:
        raise KeyError(f"Unknown style: {style_id}")
    return styles[style_id]


# --- Dimension math --------------------------------------------------------


def _even(n: int) -> int:
    n = int(round(n))
    return n - (n % 2)


def target_dims(layout: Layout, src_w: int, src_h: int) -> tuple[int, int]:
    """Output dimensions for a layout given the source display dims."""
    if layout.aspect == "source":
        w = _even(max(2, src_w))
        h = _even(max(2, src_h))
        return w, h
    w = _even(layout.aspect["w"])
    h = _even(layout.aspect["h"])
    return w, h


def scale_within(w: int, h: int, max_dim: int) -> tuple[int, int]:
    """Scale (w,h) down so the longest side <= max_dim, keeping aspect, even dims."""
    longest = max(w, h)
    if longest <= max_dim:
        return _even(w), _even(h)
    ratio = max_dim / longest
    return _even(w * ratio), _even(h * ratio)


# --- Watermark positioning (overlay expressions) ---------------------------
# Overlay vars: W/H = main (base) w/h, w/h = overlay (watermark) w/h.

_POSITIONS = {
    "top-left": ("{m}", "{m}"),
    "top-right": ("W-w-{m}", "{m}"),
    "bottom-left": ("{m}", "H-h-{m}"),
    "bottom-right": ("W-w-{m}", "H-h-{m}"),
    "center": ("(W-w)/2", "(H-h)/2"),
    "bottom-center": ("(W-w)/2", "H-h-{m}"),
    "top-center": ("(W-w)/2", "{m}"),
}


# --- The composition contract ----------------------------------------------


@dataclass
class BuiltGraph:
    filter_complex: str
    out_label: str
    width: int
    height: int
    watermark_png: str | None = None  # extra -i the caller must add, or None


def build_video_filtergraph(
    layout: Layout,
    style: Style,
    out_w: int,
    out_h: int,
    *,
    src_label: str = "0:v",
    out_label: str = "outv",
    wm_input_label: str = "1:v",
) -> BuiltGraph:
    """Compose layout + style + watermark into one filter_complex string.

    out_w/out_h are the final dimensions (already scaled for preview if needed).
    If the style has a watermark, ``watermark_png`` is set — the caller must add
    it as ``-i <png>`` at the input index matching ``wm_input_label`` (default 1),
    right after the main input.
    """
    layout_body = (
        layout.graph.replace("{W}", str(out_w))
        .replace("{H}", str(out_h))
        .replace("[IN]", f"[{src_label}]")
        .replace("[OUT]", "[__lay]")
    )

    wm_png: str | None = None
    if style.watermark:
        wm_png = _wm_path(style, out_h)

    linear: list[str] = []
    if style.filters.strip():
        linear.append(style.filters.strip())
    linear.append("format=yuv420p")
    linear.append("setsar=1")
    chain = ",".join(linear)

    if wm_png:
        margin = int(style.watermark.get("margin", max(16, int(out_h * 0.03))))
        pos = style.watermark.get("position", "bottom-right")
        xexpr, yexpr = _POSITIONS.get(pos, _POSITIONS["bottom-right"])
        xexpr = xexpr.replace("{m}", str(margin))
        yexpr = yexpr.replace("{m}", str(margin))
        tail = (
            f"[__lay]{chain}[__styled];"
            f"[__styled][{wm_input_label}]overlay={xexpr}:{yexpr}:format=auto[{out_label}]"
        )
    else:
        tail = f"[__lay]{chain}[{out_label}]"

    filter_complex = f"{layout_body};{tail}"
    return BuiltGraph(
        filter_complex=filter_complex,
        out_label=out_label,
        width=out_w,
        height=out_h,
        watermark_png=str(wm_png) if wm_png else None,
    )


@lru_cache(maxsize=256)
def _wm_path_cached(style_id: str, out_h: int) -> str | None:
    style = get_style(style_id)
    p = watermark_mod.render_watermark_png(style.watermark or {}, out_h)
    return str(p) if p else None


def _wm_path(style: Style, out_h: int) -> str | None:
    return _wm_path_cached(style.id, out_h)
