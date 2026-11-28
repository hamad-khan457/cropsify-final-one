"""Service-to-service authentication.

The only caller is the Node API, over the private network. It sends a shared
secret as X-Service-Token; the user behind the request was already
authenticated there, and nothing here depends on who they are.
"""
from __future__ import annotations

import hmac

from fastapi import Header, HTTPException

from app import config


def require_service_token(x_service_token: str | None = Header(default=None)) -> None:
    expected = config.SERVICE_TOKEN
    supplied = x_service_token or ""
    # No configured token disables the API; constant-time comparison so the
    # token cannot be guessed a character at a time.
    if not expected or not hmac.compare_digest(supplied.encode(), expected.encode()):
        raise HTTPException(401, "missing or invalid X-Service-Token")
