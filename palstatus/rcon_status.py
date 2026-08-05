"""Palworld status via Source RCON (ShowPlayers)."""

from __future__ import annotations

import logging
import re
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


def fetch_status(
    host: str,
    port: int,
    password: str,
    timeout: float = 5.0,
) -> ServerStatus:
    """Connect over RCON and return online + player count."""
    try:
        with Client(host, port, passwd=password, timeout=timeout) as client:
            response = client.run("ShowPlayers")
        players = count_players(response)
        return ServerStatus(online=True, player_count=players)
    except Exception as exc:  # noqa: BLE001 — any RCON failure means offline/unreachable
        logger.warning("RCON check failed: %s", exc)
        return ServerStatus(online=False, player_count=0, error=str(exc))
