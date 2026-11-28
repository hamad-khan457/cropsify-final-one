"""The service's only network client — plain urllib, no extra dependency.

Providers take a `fetch` callable rather than calling this directly, so the tests
serve a STAC catalogue and synthetic Sentinel-2 files from memory: a passing suite
proves the decoding, not the network.
"""
from __future__ import annotations

import json
import time
import urllib.error
import urllib.request
from dataclasses import dataclass


@dataclass
class Response:
    status: int
    body: bytes

    @property
    def ok(self) -> bool:
        return 200 <= self.status < 300

    def json(self):
        return json.loads(self.body.decode("utf-8"))


#: Bytes per socket read. Small enough that the deadline is checked often.
_CHUNK = 64 * 1024


def fetch(url: str, *, method: str = "GET", headers: dict | None = None,
          body: bytes | None = None, timeout: float = 60.0) -> Response:
    """One HTTP request. An HTTP error status is returned, not raised; only a
    network failure (DNS, refused, timeout) raises.

    `timeout` bounds the whole request, as the Node reader's AbortSignal did.
    urllib's own timeout is per socket operation, so a connection that trickles a
    few bytes every few seconds would never trip it and could hang a run for
    good; the body is read in chunks against a deadline instead. A request can
    overrun by at most one socket operation (itself bounded by `timeout`).
    """
    deadline = time.monotonic() + timeout
    req = urllib.request.Request(url, data=body, method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:  # noqa: S310 - fixed https endpoints
            chunks = []
            while chunk := r.read1(_CHUNK):
                chunks.append(chunk)
                if time.monotonic() > deadline:
                    raise TimeoutError(f"{method} {url}: not complete within {timeout:.0f} s")
            return Response(r.status, b"".join(chunks))
    except urllib.error.HTTPError as e:
        return Response(e.code, e.read() or b"")
