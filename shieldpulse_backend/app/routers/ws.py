"""Authenticated WebSocket endpoint for smooth real-time mobile sync.

Endpoint:
- WS /api/v1/ws

SP-005 Security:
- Authenticates via `Authorization: Bearer <JWT>` HTTP upgrade header OR via an
  initial JSON auth frame `{"type": "auth", "token": "<JWT>"}` (5s timeout).
- Rejects JWTs passed in URL query parameters (`?token=...`) so credentials are
  never exposed in Uvicorn access logs or proxy URLs.
- Runs sync SQLAlchemy user verification on a worker thread via `anyio.to_thread`.
"""

import asyncio
import json
import time

import anyio
from fastapi import APIRouter, WebSocket, WebSocketDisconnect

from app.core.realtime import realtime_hub
from app.core.security import decode_access_token
from app.db.session import get_session_factory
from app.models.user import User

ws_router = APIRouter(tags=["Realtime"])

WS_CLOSE_UNAUTHORIZED = 4401
_AUTH_HANDSHAKE_TIMEOUT_SECONDS = 5.0
_WS_IDLE_TIMEOUT_SECONDS = 110.0


def _extract_bearer_token(auth_header: str | None) -> str | None:
    if not auth_header:
        return None
    parts = auth_header.strip().split(" ", 1)
    if len(parts) != 2 or parts[0].lower() != "bearer":
        return None
    token = parts[1].strip()
    return token if token else None


def _authenticate_ws_token(token: str | None) -> tuple[str, float | None] | None:
    if not token:
        return None
    payload = decode_access_token(token)
    if payload is None:
        return None
    user_id = payload.get("sub")
    if not isinstance(user_id, str) or not user_id:
        return None
    raw_exp = payload.get("exp")
    exp_ts = float(raw_exp) if isinstance(raw_exp, (int, float)) else None

    db = get_session_factory()()
    try:
        user = db.get(User, user_id)
        if user is None or not user.is_active:
            return None
        return user.id, exp_ts
    finally:
        db.close()


@ws_router.websocket("/ws")
async def realtime_sync_socket(websocket: WebSocket) -> None:
    # SP-005: Reject tokens passed via query string so JWTs are never logged in URLs.
    if "token" in websocket.query_params:
        await websocket.close(code=WS_CLOSE_UNAUTHORIZED)
        return

    header_token = _extract_bearer_token(websocket.headers.get("authorization"))
    user_id: str | None = None
    exp_ts: float | None = None

    if header_token is not None:
        auth_result = await anyio.to_thread.run_sync(_authenticate_ws_token, header_token)
        if auth_result is None:
            # Accept before closing so mobile clients receive close code 4401
            # instead of a raw HTTP 403 upgrade failure with null closeCode.
            await websocket.accept()
            await websocket.close(code=WS_CLOSE_UNAUTHORIZED)
            return
        user_id, exp_ts = auth_result
        await realtime_hub.connect(user_id, websocket)
    else:
        # Support first-message auth handshake for clients unable to set WS headers.
        await websocket.accept()
        try:
            raw_auth = await asyncio.wait_for(
                websocket.receive_text(),
                timeout=_AUTH_HANDSHAKE_TIMEOUT_SECONDS,
            )
            auth_msg = json.loads(raw_auth)
        except (asyncio.TimeoutError, WebSocketDisconnect, json.JSONDecodeError):
            await websocket.close(code=WS_CLOSE_UNAUTHORIZED)
            return

        if (
            not isinstance(auth_msg, dict)
            or auth_msg.get("type") != "auth"
            or not isinstance(auth_msg.get("token"), str)
        ):
            await websocket.close(code=WS_CLOSE_UNAUTHORIZED)
            return

        auth_result = await anyio.to_thread.run_sync(
            _authenticate_ws_token, auth_msg.get("token")
        )
        if auth_result is None:
            await websocket.close(code=WS_CLOSE_UNAUTHORIZED)
            return
        user_id, exp_ts = auth_result
        realtime_hub.register_accepted(user_id, websocket)

    try:
        await websocket.send_json({"type": "connected", "user_id": user_id})
        while True:
            if exp_ts is not None and time.time() >= exp_ts:
                await websocket.close(code=WS_CLOSE_UNAUTHORIZED)
                break
            try:
                raw = await asyncio.wait_for(
                    websocket.receive_text(),
                    timeout=_WS_IDLE_TIMEOUT_SECONDS,
                )
            except asyncio.TimeoutError:
                # Reap dead/zombie sockets after 3 missed 25s client heartbeats.
                await websocket.close(code=1001)
                break
            try:
                msg = json.loads(raw)
            except json.JSONDecodeError:
                continue
            if isinstance(msg, dict) and msg.get("type") == "ping":
                if exp_ts is not None and time.time() >= exp_ts:
                    await websocket.close(code=WS_CLOSE_UNAUTHORIZED)
                    break
                await websocket.send_json({"type": "pong"})
    except WebSocketDisconnect:
        pass
    finally:
        realtime_hub.disconnect(user_id, websocket)
