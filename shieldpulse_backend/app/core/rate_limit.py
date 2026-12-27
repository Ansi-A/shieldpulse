"""Lightweight, thread-safe in-memory sliding-window rate limiter.

Protects public authentication, circle-join, and on-demand location ping
endpoints against brute-force and spam bursts with zero external dependencies.
"""

from collections import OrderedDict, deque
from threading import Lock
import time
from typing import Deque

from fastapi import HTTPException, Request, status

from app.core.config import get_settings


class SlidingWindowRateLimiter:
    """In-memory sliding-window counter keyed by arbitrary string."""

    def __init__(
        self,
        *,
        max_requests: int,
        window_seconds: float,
        max_keys: int = 5000,
    ) -> None:
        self.max_requests = max_requests
        self.window_seconds = window_seconds
        self.max_keys = max_keys
        self._hits: OrderedDict[str, Deque[float]] = OrderedDict()
        self._lock = Lock()

    def check_and_record(self, key: str, *, now: float | None = None) -> bool:
        """Return True if allowed (and record hit), False if rate limit exceeded."""
        ts = time.monotonic() if now is None else now
        cutoff = ts - self.window_seconds
        with self._lock:
            bucket = self._hits.get(key)
            if bucket is None:
                bucket = deque()
                self._hits[key] = bucket
            else:
                self._hits.move_to_end(key)
            while bucket and bucket[0] <= cutoff:
                bucket.popleft()
            if len(bucket) >= self.max_requests:
                return False
            bucket.append(ts)
            # O(1) LRU eviction prevents O(K) lock stalls under spoofed-IP floods.
            while len(self._hits) > self.max_keys:
                self._hits.popitem(last=False)
            return True

    def reset(self) -> None:
        with self._lock:
            self._hits.clear()


auth_rate_limiter = SlidingWindowRateLimiter(max_requests=20, window_seconds=60.0)
join_rate_limiter = SlidingWindowRateLimiter(max_requests=15, window_seconds=60.0)
live_ping_rate_limiter = SlidingWindowRateLimiter(max_requests=1, window_seconds=10.0)


def client_ip_from_request(request: Request | None) -> str:
    if request is None:
        return "unknown"
    direct_host = request.client.host if (request.client and request.client.host) else None
    # QP-ADV-023: Only trust X-Forwarded-For when arriving through a local
    # trusted reverse proxy/tunnel (127.0.0.1 / ::1), preventing header spoofing.
    if direct_host in ("127.0.0.1", "::1", "localhost"):
        forwarded = request.headers.get("x-forwarded-for")
        if forwarded:
            return forwarded.split(",")[0].strip()
    if direct_host:
        return direct_host
    return "unknown"


def enforce_rate_limit(
    limiter: SlidingWindowRateLimiter,
    key: str,
    *,
    detail: str = "Too many requests. Please wait a moment and try again.",
    bypass_in_test: bool = True,
) -> None:
    if bypass_in_test and get_settings().app_env == "test":
        return
    if not limiter.check_and_record(key):
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail=detail,
            headers={"Retry-After": str(int(limiter.window_seconds))},
        )
