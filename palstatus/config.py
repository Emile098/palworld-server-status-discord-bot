"""Configuration loaded from environment / .env."""

from __future__ import annotations

import os
from dataclasses import dataclass

from dotenv import load_dotenv

load_dotenv()


def _require(name: str) -> str:
    value = os.getenv(name, "").strip()
    if not value:
        raise SystemExit(f"Missing required environment variable: {name}")
    return value


def _int(name: str, default: int) -> int:
    raw = os.getenv(name)
    if raw is None or raw.strip() == "":
        return default
    return int(raw)


@dataclass(frozen=True)
class Config:
    discord_token: str
    discord_channel_id: int
    rcon_host: str
    rcon_port: int
    rcon_password: str
    poll_interval_seconds: int
    rcon_timeout_seconds: float
    channel_name_online: str
    channel_name_offline: str
    max_players: int

    @classmethod
    def from_env(cls) -> Config:
        return cls(
            discord_token=_require("DISCORD_BOT_TOKEN"),
            discord_channel_id=int(_require("DISCORD_CHANNEL_ID")),
            rcon_host=_require("RCON_HOST"),
            rcon_port=_int("RCON_PORT", 25575),
            rcon_password=_require("RCON_PASSWORD"),
            poll_interval_seconds=max(15, _int("POLL_INTERVAL_SECONDS", 60)),
            rcon_timeout_seconds=float(os.getenv("RCON_TIMEOUT_SECONDS", "5")),
            channel_name_online=os.getenv(
                "CHANNEL_NAME_ONLINE", "🟢｜online｜{players}"
            ),
            channel_name_offline=os.getenv("CHANNEL_NAME_OFFLINE", "🔴｜offline"),
            max_players=_int("MAX_PLAYERS", 32),
        )
