"""Real-time WebSocket hub for live synchronization across connected devices.

Zero-knowledge guarantee:
- Only broadcasts structural change notifications (circle membership/approval/
  invite rotation) and opaque AES-256-GCM ciphertext location packets.
- NEVER handles plaintext normal coordinates or symmetric encryption keys.
"""

import asyncio
from collections import defaultdict
from typing import Any, Dict, Iterable, Set

from fastapi import WebSocket


class RealtimeHub:
    """In-memory per-user WebSocket registry with thread-safe sync broadcasting."""

    def __init__(self) -> None:
        self._connections: Dict[str, Set[WebSocket]] = defaultdict(set)
        self._loop: asyncio.AbstractEventLoop | None = None
        self._background_tasks: Set[asyncio.Task[Any]] = set()

    def bind_loop(self, loop: asyncio.AbstractEventLoop) -> None:
        self._loop = loop

    async def connect(self, user_id: str, websocket: WebSocket) -> None:
        await websocket.accept()
        self._connections[user_id].add(websocket)

    def register_accepted(self, user_id: str, websocket: WebSocket) -> None:
        """Register a WebSocket that was already accepted (e.g. post-handshake auth)."""
        self._connections[user_id].add(websocket)

    def disconnect(self, user_id: str, websocket: WebSocket) -> None:
        sockets = self._connections.get(user_id)
        if not sockets:
            return
        sockets.discard(websocket)
        if not sockets:
            self._connections.pop(user_id, None)

    def is_user_online(self, user_id: str) -> bool:
        """Return True if the user currently has at least one active WebSocket."""
        return bool(self._connections.get(user_id))

    def _schedule_broadcast(
        self,
        target_ids: list[str],
        event: Dict[str, Any],
    ) -> None:
        task = asyncio.create_task(self.notify_users(target_ids, event))
        self._background_tasks.add(task)
        task.add_done_callback(self._background_tasks.discard)

    async def _send_with_timeout(
        self,
        user_id: str,
        ws: WebSocket,
        event: Dict[str, Any],
        timeout_seconds: float = 3.0,
    ) -> None:
        try:
            await asyncio.wait_for(ws.send_json(event), timeout=timeout_seconds)
        except Exception:  # noqa: BLE001
            self.disconnect(user_id, ws)

    async def notify_users(
        self,
        user_ids: Iterable[str],
        event: Dict[str, Any],
    ) -> None:
        """Fan out concurrently with per-socket timeout so a slow phone never delays SOS."""
        unique_ids = set(user_ids)
        coros = []
        for user_id in unique_ids:
            sockets = list(self._connections.get(user_id, ()))
            for ws in sockets:
                coros.append(self._send_with_timeout(user_id, ws, event))
        if coros:
            await asyncio.gather(*coros, return_exceptions=True)

    def broadcast_from_sync(
        self,
        user_ids: Iterable[str],
        event: Dict[str, Any],
    ) -> None:
        """Schedule a WebSocket broadcast safely from a synchronous route thread."""
        target_ids = list(set(user_ids))
        if not target_ids:
            return
        loop = self._loop
        if loop is None or loop.is_closed():
            return
        try:
            loop.call_soon_threadsafe(
                self._schedule_broadcast,
                target_ids,
                event,
            )
        except RuntimeError:
            pass


realtime_hub = RealtimeHub()
