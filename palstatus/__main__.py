"""Entry point for the Palworld Discord status bot."""

from __future__ import annotations

import logging
import sys

import discord

from palstatus.bot import PalworldStatusBot
from palstatus.config import Config


def main() -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
        stream=sys.stdout,
    )
    log = logging.getLogger("palstatus")

    try:
        cfg = Config.from_env()
    except SystemExit as exc:
        # Config.from_env already printed the missing var
        raise SystemExit(exc.code if isinstance(exc.code, int) else 1) from exc

    bot = PalworldStatusBot(cfg)
    try:
        bot.run(cfg.discord_token, log_handler=None)
    except discord.LoginFailure:
        log.error(
            "Discord rejected the bot token. Re-run: palbot-configure "
            "(copy the token again from the Discord Developer Portal → Bot)."
        )
        raise SystemExit(1) from None
    except discord.PrivilegedIntentsRequired as exc:
        log.error("Discord privileged intents issue: %s", exc)
        raise SystemExit(1) from None
    except Exception:
        log.exception("Bot crashed on startup")
        raise SystemExit(1) from None


if __name__ == "__main__":
    main()
