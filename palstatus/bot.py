"""Discord bot: mirror Palworld RCON status into a channel name."""

from __future__ import annotations

import asyncio
import logging
import re

import discord

from palstatus.config import Config
from palstatus.rcon_status import ServerStatus, fetch_status

logger = logging.getLogger(__name__)

# Discord channel names: keep under 100 chars; strip disallowed control chars
_BAD_CHARS = re.compile(r"[\n\r\t]")


def format_channel_name(cfg: Config, status: ServerStatus) -> str:
    if not status.online:
        name = cfg.channel_name_offline
    else:
        # Discord strips "/" from channel names, so "2/32" becomes "232".
        # Use a hyphen instead: "2-32".
        if cfg.max_players > 0:
            players = f"{status.player_count}-{cfg.max_players}"
        else:
            players = str(status.player_count)
        name = cfg.channel_name_online.format(
            players=players,
            count=status.player_count,
            max=cfg.max_players,
        )
    name = _BAD_CHARS.sub("", name).strip()
    # Defensive: Discord also rejects/strips these in channel names
    name = name.replace("/", "-").replace("\\", "-")
    return name[:100] or "server-status"


class PalworldStatusBot(discord.Client):
    def __init__(self, cfg: Config) -> None:
        intents = discord.Intents.default()
        super().__init__(intents=intents)
        self.cfg = cfg
        self._last_name: str | None = None
        self._poll_task: asyncio.Task | None = None

    async def setup_hook(self) -> None:
        self._poll_task = asyncio.create_task(self._poll_loop(), name="rcon-poll")

    async def on_ready(self) -> None:
        logger.info("Logged in as %s (%s)", self.user, self.user and self.user.id)

    async def close(self) -> None:
        if self._poll_task and not self._poll_task.done():
            self._poll_task.cancel()
            try:
                await self._poll_task
            except asyncio.CancelledError:
                pass
        await super().close()

    async def _poll_loop(self) -> None:
        # Wait until the gateway is ready before first rename
        await self.wait_until_ready()
        while not self.is_closed():
            try:
                await self._update_channel()
            except Exception:
                logger.exception("Unexpected error while updating channel")
            await asyncio.sleep(self.cfg.poll_interval_seconds)

    async def _update_channel(self) -> None:
        status = await asyncio.to_thread(
            fetch_status,
            self.cfg.rcon_host,
            self.cfg.rcon_port,
            self.cfg.rcon_password,
            self.cfg.rcon_timeout_seconds,
        )
        desired = format_channel_name(self.cfg, status)

        if desired == self._last_name:
            logger.debug(
                "Status unchanged (%s, players=%s); skipping rename",
                "online" if status.online else "offline",
                status.player_count,
            )
            return

        channel = self.get_channel(self.cfg.discord_channel_id)
        if channel is None:
            try:
                channel = await self.fetch_channel(self.cfg.discord_channel_id)
            except discord.HTTPException as exc:
                logger.error("Cannot fetch channel %s: %s", self.cfg.discord_channel_id, exc)
                return

        if not hasattr(channel, "edit") or not hasattr(channel, "name"):
            logger.error("Channel %s is not renameable", self.cfg.discord_channel_id)
            return

        if channel.name == desired:
            self._last_name = desired
            return

        try:
            await channel.edit(name=desired, reason="Palworld RCON status update")
            self._last_name = desired
            logger.info(
                "Channel renamed to %r (online=%s, players=%s)",
                desired,
                status.online,
                status.player_count,
            )
        except discord.HTTPException as exc:
            # Channel renames are heavily rate-limited (~2 / 10 min). Keep last known
            # name so we retry on the next poll instead of spinning.
            logger.warning("Failed to rename channel (rate limit or permissions): %s", exc)
