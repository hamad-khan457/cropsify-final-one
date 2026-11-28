"""app.imagery.http — the deadline is for the whole request, not each socket read."""
from __future__ import annotations

import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest

from app.imagery import http


class _Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):  # keep pytest output clean
        pass

    def do_GET(self):
        body = b"x" * 200_000
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.path == "/trickle":
            # A byte every 0.1 s: each socket read succeeds well inside any
            # per-operation timeout, so only a total deadline can stop it.
            try:
                for b in body:
                    self.wfile.write(bytes([b]))
                    self.wfile.flush()
                    time.sleep(0.1)
            except (BrokenPipeError, ConnectionResetError):
                pass
        else:
            self.wfile.write(body)


@pytest.fixture()
def server():
    srv = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    srv.daemon_threads = True
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    yield f"http://127.0.0.1:{srv.server_address[1]}"
    srv.shutdown()


def test_reads_the_whole_body(server):
    res = http.fetch(f"{server}/full", timeout=10)
    assert res.ok and len(res.body) == 200_000


def test_a_trickling_connection_hits_the_deadline(server):
    started = time.monotonic()
    with pytest.raises(TimeoutError):
        http.fetch(f"{server}/trickle", timeout=1)
    # The deadline, plus at most one socket read — not the ~6 h the body would take.
    assert time.monotonic() - started < 3
