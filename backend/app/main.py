"""edidom FastAPI application."""

from __future__ import annotations

from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from . import config
from .db import init_db
from .jobs.manager import manager
from .routers import editor, highlights, jobs, media


@asynccontextmanager
async def lifespan(app: FastAPI):
    config.ensure_dirs()
    init_db()
    # Mark jobs orphaned by a previous crash/reload as failed.
    manager.reconcile_on_startup()
    try:
        yield
    finally:
        manager.shutdown()


app = FastAPI(title="edidom", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://localhost:5173",
        "http://127.0.0.1:5173",
    ],
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(media.router)
app.include_router(editor.router)
app.include_router(jobs.router)
app.include_router(highlights.router)


@app.get("/api/health")
def health() -> dict:
    return {"ok": True, "anthropic_key": bool(config.ANTHROPIC_API_KEY)}
