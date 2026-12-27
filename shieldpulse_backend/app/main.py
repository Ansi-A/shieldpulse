"""ShieldPulse Core FastAPI entry point."""

import asyncio
import logging
from contextlib import asynccontextmanager
from typing import AsyncIterator

import anyio
from fastapi import FastAPI, HTTPException, status
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import text

from app.core.config import get_settings
from app.core.realtime import realtime_hub
from app.db.session import get_session_factory, init_db
from app.routers.auth import auth_router, users_router
from app.routers.circles import circles_router, keys_router
from app.routers.locations import locations_router
from app.routers.safety import (
    process_deadman_switch_timeouts,
    process_overdue_check_ins,
    safety_router,
)
from app.routers.ws import ws_router
from app.routers.zones import zones_router


logger = logging.getLogger(__name__)


def _run_overdue_watchdog_sweep() -> int:
    db = get_session_factory()()
    total = 0
    try:
        try:
            total += process_overdue_check_ins(db)
        except Exception:  # noqa: BLE001
            db.rollback()
            logger.exception("Overdue check-in watchdog sweep failed; continuing to Dead-Man sweep.")
        try:
            total += process_deadman_switch_timeouts(db)
        except Exception:  # noqa: BLE001
            db.rollback()
            logger.exception("Dead-Man switch watchdog sweep failed.")
        return total
    finally:
        db.close()


async def _overdue_watchdog_loop() -> None:
    while True:
        try:
            await asyncio.sleep(10)
            await anyio.to_thread.run_sync(_run_overdue_watchdog_sweep)
        except asyncio.CancelledError:
            break
        except Exception:  # noqa: BLE001
            # Never crash the background watchdog loop on transient SQLite hiccups.
            continue


@asynccontextmanager
async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
    """Initialize database schema, bind WS event loop, and start local overdue watchdog."""
    init_db()
    realtime_hub.bind_loop(asyncio.get_running_loop())
    settings = get_settings()
    watchdog_task: asyncio.Task[None] | None = None
    if settings.app_env != "test":
        watchdog_task = asyncio.create_task(_overdue_watchdog_loop())
    try:
        yield
    finally:
        if watchdog_task is not None:
            watchdog_task.cancel()
            try:
                await watchdog_task
            except asyncio.CancelledError:
                pass


def create_app() -> FastAPI:
    settings = get_settings()

    application = FastAPI(
        title=settings.app_name,
        version="0.1.0",
        description=(
            "Zero-knowledge personal safety API for ShieldPulse Core: "
            "authentication, trusted safety circles, E2EE locations & safe zones, "
            "safety check-ins, SOS delivery tracking, and live WebSockets."
        ),
        lifespan=lifespan,
    )

    if settings.cors_origin_list:
        application.add_middleware(
            CORSMiddleware,
            allow_origins=settings.cors_origin_list,
            allow_credentials=True,
            allow_methods=["*"],
            allow_headers=["*"],
        )

    @application.get("/health", tags=["Health"])
    def health() -> dict[str, str]:
        db = get_session_factory()()
        try:
            db.execute(text("SELECT 1"))
        except Exception as exc:  # noqa: BLE001
            raise HTTPException(
                status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
                detail="Database connectivity check failed.",
            ) from exc
        finally:
            db.close()
        return {
            "status": "ok",
            "database": "ok",
            "service": "shieldpulse-core",
            "version": "0.1.0",
        }

    application.include_router(auth_router, prefix=settings.api_v1_prefix)
    application.include_router(users_router, prefix=settings.api_v1_prefix)
    application.include_router(keys_router, prefix=settings.api_v1_prefix)
    application.include_router(circles_router, prefix=settings.api_v1_prefix)
    application.include_router(locations_router, prefix=settings.api_v1_prefix)
    application.include_router(safety_router, prefix=settings.api_v1_prefix)
    application.include_router(zones_router, prefix=settings.api_v1_prefix)
    application.include_router(ws_router, prefix=settings.api_v1_prefix)
    return application


app = create_app()
