"""Palworld status via Source RCON (ShowPlayers)."""

from __future__ import annotations

import logging
import re
import time
from dataclasses import dataclass

from rcon.source import Client

logger = logging.getLogger(__name__)

# ShowPlayers usually returns CSV lines: name,playeruid,steamid
_PLAYER_LINE = re.compile(r"^[^,\n]+,[^,]+,[^,]+$")


@dataclass(frozen=True)
class ServerStatus:
    online: bool
    player_count: int
    error: str | None = None


def count_players(show_players_response: str) -> int:
    """Parse ShowPlayers RCON output into a player count."""
    text = (show_players_response or "").strip()
    if not text:
        return 0

    count = 0
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        # Skip common header / empty responses
        lower = line.lower()
        if lower in {"name,playeruid,steamid", "name,player uid,steam id"}:
            continue
        if "no players" in lower:
            continue
        if _PLAYER_LINE.match(line):
            count += 1
            continue
        # Fallback: non-empty non-header lines that look like player rows
        if line.count(",") >= 2 and not lower.startswith("welcome"):
            count += 1
    return count


def _rcon_show_players(
    host: str,
    port: int,
    password: str,
    timeout: float,
) -> str:
    """Run ShowPlayers with Palworld-tolerant RCON options.

    Palworld's RCON often replies with packet id 0 instead of echoing the
    request id, which makes strict Source RCON clients raise
    "packet ID mismatch". enforce_id=False accepts those replies.
    """
    with Client(host, port, passwd=password, timeout=timeout) as client:
        return client.run("ShowPlayers", enforce_id=False)


def fetch_status(
    host: str,
    port: int,
    password: str,
    timeout: float = 5.0,
    retries: int = 3,
) -> ServerStatus:
    """Connect over RCON and return online + player count."""
    last_error: str | None = None

    for attempt in range(1, max(1, retries) + 1):
        try:
            response = _rcon_show_players(host, port, password, timeout)
            players = count_players(response)
            return ServerStatus(online=True, player_count=players)
        except Exception as exc:  # noqa: BLE001 — treat RCON failures as offline
            last_error = str(exc)
            logger.warning(
                "RCON check failed (attempt %s/%s): %s",
                attempt,
                retries,
                exc,
            )
            if attempt < retries:
                time.sleep(min(2.0, timeout))

    return ServerStatus(online=False, player_count=0, error=last_error)
