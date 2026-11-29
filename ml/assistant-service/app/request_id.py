"""X-Request-ID: one id that follows a request through every service (observability).

The Node API makes an id for each incoming request and sends it on every call to a
service. This middleware takes it (or makes one for a direct call), returns it on the
response, and puts it on every log record written while the request is handled, so
one request can be followed across the backend's and this service's logs. The
language-model client forwards it too.

A plain ASGI middleware, not BaseHTTPMiddleware, so streamed answers keep the id for
as long as they stream.
"""
from __future__ import annotations

import contextvars
import logging
import re
import time
import uuid

HEADER = "X-Request-ID"
_HEADER_BYTES = HEADER.lower().encode()
_VALID = re.compile(r"^[A-Za-z0-9._-]{8,64}$")
current = contextvars.ContextVar("request_id", default="-")
access_log = logging.getLogger("access")


class RequestIdMiddleware:
    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        supplied = next((v.decode("latin-1") for k, v in scope.get("headers", []) if k == _HEADER_BYTES), "")
        rid = supplied if _VALID.match(supplied) else uuid.uuid4().hex
        token = current.set(rid)
        started = time.monotonic()

        async def send_with_id(message):
            if message["type"] == "http.response.start":
                headers = [(k, v) for k, v in message.get("headers", []) if k != _HEADER_BYTES]
                message = {**message, "headers": [*headers, (_HEADER_BYTES, rid.encode())]}
                # The access line, with the id (uvicorn's own runs with --no-access-log);
                # not for the health probe Docker sends every 30 s.
                if not scope["path"].endswith("/health"):
                    access_log.info("%s %s %s %.0f ms", scope["method"], scope["path"], message["status"],
                                    (time.monotonic() - started) * 1000)
            await send(message)

        try:
            await self.app(scope, receive, send_with_id)
        finally:
            current.reset(token)


class RequestIdFilter(logging.Filter):
    """Adds `request_id` to every record, for the log format."""

    def filter(self, record: logging.LogRecord) -> bool:
        record.request_id = current.get()
        return True


def configure_logging() -> None:
    handler = logging.StreamHandler()
    handler.addFilter(RequestIdFilter())
    handler.setFormatter(logging.Formatter("%(levelname)s [%(request_id)s] %(name)s: %(message)s"))
    root = logging.getLogger()
    root.handlers[:] = [handler]
    root.setLevel(logging.INFO)
