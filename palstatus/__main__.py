"""Entry point for the Palworld Discord status bot."""

from __future__ import annotations

import logging
import sys

from palstatus.bot import PalworldStatusBot
from palstatus.config import Config


def main() -> None:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
        stream=sys.stdout,
    )
    cfg = Config.from_env()
    bot = PalworldStatusBot(cfg)
    bot.run(cfg.discord_token, log_handler=None)


if __name__ == "__main__":
    main()
