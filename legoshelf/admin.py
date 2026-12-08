"""Grown-ups only: adding, removing and re-tagging sets needs the admin PIN.

Everyone on the home network can browse and read. Writes need a token, which the
PIN buys: the web page keeps it in a cookie, the iPad app sends it as a Bearer
header. The token is an HMAC over its own expiry, so there is no session store
and a restart doesn't log anyone out. Rotating LEGOSHELF_SECRET logs everyone out.

The PIN is short, so guessing is throttled: 5 wrong in 15 minutes locks the PIN
out for 15 minutes, for everyone. A kid can't brute-force it; the cost is that a
kid hammering it also locks the grown-up out for a quarter hour.
"""

from __future__ import annotations

import hashlib
import hmac
import os
import secrets
import time

from fastapi import HTTPException, Request

COOKIE = "ls_admin"
TOKEN_DAYS = 365
MAX_FAILS, WINDOW_S = 5, 900

_fails: list[float] = []


def hash_pin(pin: str, salt: str | None = None, rounds: int = 200_000) -> str:
    salt = salt or secrets.token_hex(16)
    h = hashlib.pbkdf2_hmac("sha256", pin.encode(), bytes.fromhex(salt), rounds).hex()
    return f"pbkdf2${rounds}${salt}${h}"


def pin_matches(pin: str, stored: str) -> bool:
    try:
        _, rounds, salt, _h = stored.split("$")
    except ValueError:
        return False
    return hmac.compare_digest(hash_pin(pin, salt, int(rounds)), stored)


def _secret() -> bytes:
    s = os.environ.get("LEGOSHELF_SECRET", "")
    if len(s) < 32:
        raise HTTPException(503, "Admin isn't set up on this shelf yet")
    return s.encode()


def make_token(now: float | None = None) -> str:
    exp = int((now or time.time()) + TOKEN_DAYS * 86400)
    sig = hmac.new(_secret(), f"admin|{exp}".encode(), hashlib.sha256).hexdigest()
    return f"v1.{exp}.{sig}"


def token_ok(token: str | None, now: float | None = None) -> bool:
    if not token:
        return False
    try:
        v, exp, sig = token.split(".")
        if v != "v1" or int(exp) < (now or time.time()):
            return False
        good = hmac.new(_secret(), f"admin|{exp}".encode(), hashlib.sha256).hexdigest()
    except (ValueError, HTTPException):
        return False
    return hmac.compare_digest(sig, good)


def request_token(request: Request) -> str | None:
    auth = request.headers.get("authorization", "")
    if auth.lower().startswith("bearer "):
        return auth[7:].strip()
    return request.cookies.get(COOKIE)


def is_admin(request: Request) -> bool:
    return token_ok(request_token(request))


def require_admin(request: Request) -> None:
    if not is_admin(request):
        raise HTTPException(403, "Only a grown-up can do that. Unlock with the admin PIN first.")


def check_pin(pin: str, now: float | None = None) -> str:
    """The token for a right PIN; raises 429 while locked out, 401 for a wrong PIN."""
    now = now or time.time()
    _fails[:] = [t for t in _fails if now - t < WINDOW_S]
    if len(_fails) >= MAX_FAILS:
        wait = int(WINDOW_S - (now - _fails[0])) // 60 + 1
        raise HTTPException(429, f"Too many wrong PINs. Try again in about {wait} minutes.")
    stored = os.environ.get("LEGOSHELF_ADMIN_PIN_HASH", "")
    if not stored:
        raise HTTPException(503, "Admin isn't set up on this shelf yet")
    if not pin_matches(pin.strip(), stored):
        _fails.append(now)
        raise HTTPException(401, "That PIN isn't right")
    _fails.clear()
    return make_token(now)
