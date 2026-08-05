# Palworld Discord Status Bot (RCON)

Updates a Discord **channel name** with your Palworld server’s online/offline state and player count, polled over **Source RCON**.

Example names:

- `🟢｜online｜3/32`
- `🔴｜offline`

Designed to run in a small **Proxmox LXC** (Debian/Ubuntu) via systemd.

## How it works

1. Every `POLL_INTERVAL_SECONDS` (default 60), the bot opens an RCON session to your Palworld host.
2. It runs `ShowPlayers` and counts connected players.
3. If RCON fails (server down, wrong password, firewall), status is treated as **offline**.
4. The configured Discord channel is renamed only when the status string changes (helps with Discord’s strict rename rate limit: ~2 renames / 10 minutes).

## Prerequisites

### Palworld server

In `PalWorldSettings.ini` (or your host panel):

```ini
RCONEnabled=True
RCONPort=25575
AdminPassword="YourStrongPassword"
```

Restart the game server after changing these. From the LXC, the RCON port must be reachable (same LAN/VPC or firewall allowlist).

### Discord bot

1. Create an application at [Discord Developer Portal](https://discord.com/developers/applications).
2. Bot → Add Bot → copy the **token**.
3. Enable no special privileged intents (default intents are enough).
4. OAuth2 → URL Generator → scopes: `bot` → permissions: **Manage Channels**.
5. Invite the bot to your server.
6. Create (or pick) a channel whose name should show status, then copy its **channel ID** (Developer Mode → right‑click channel → Copy Channel ID).

## Quick start (local / LXC)

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env
# edit .env
python -m palstatus
```

### `.env`

| Variable | Required | Description |
| --- | --- | --- |
| `DISCORD_BOT_TOKEN` | yes | Bot token |
| `DISCORD_CHANNEL_ID` | yes | Channel to rename |
| `RCON_HOST` | yes | Palworld host/IP |
| `RCON_PORT` | no | Default `25575` |
| `RCON_PASSWORD` | yes | Same as `AdminPassword` |
| `POLL_INTERVAL_SECONDS` | no | Default `60` (minimum 15) |
| `RCON_TIMEOUT_SECONDS` | no | Default `5` |
| `CHANNEL_NAME_ONLINE` | no | Template; `{players}`, `{count}`, `{max}` |
| `CHANNEL_NAME_OFFLINE` | no | Offline channel name |
| `MAX_PLAYERS` | no | Used in `{players}` as `n/max`; `0` = count only |

## Proxmox LXC deploy (recommended)

**One command** on the Proxmox host creates the LXC, installs everything, then opens an **on-screen setup wizard** in your terminal.

### One-liner (Proxmox host, as root)

```bash
curl -fsSL https://raw.githubusercontent.com/Emile098/palworld-server-status-discord-bot/main/install.sh | bash
```

Until this PR is merged, use the branch:

```bash
curl -fsSL https://raw.githubusercontent.com/Emile098/palworld-server-status-discord-bot/cursor/proxmox-lxc-one-shot-9241/install.sh | REPO_BRANCH=cursor/proxmox-lxc-one-shot-9241 bash
```

Or from a clone:

```bash
git clone https://github.com/Emile098/palworld-server-status-discord-bot.git
cd palworld-server-status-discord-bot
./install.sh
```

Optional flags (same as the underlying creator):

```bash
./install.sh --ctid 120 \
  --bridge vmbr0 \
  --ip ip=192.168.1.80/24,gw=192.168.1.1 \
  --storage local-lvm
```

If `--ctid` is omitted, the next free ID from 120 upward is chosen automatically.

### Setup wizard

After the container is built, the installer launches `palbot-configure` in your terminal and asks for:

- Discord bot token
- Discord channel ID
- RCON host / port / password
- Optional: max players, poll interval, channel name templates

It writes `/opt/palworld-discord-bot/.env`, starts the service, and shows status.

Re-run anytime:

```bash
pct enter <CTID>
palbot-configure
```

Skip the wizard during install with `./install.sh --no-wizard`.

### Manual install (existing LXC)

```bash
./deploy/lxc-setup.sh
palbot-configure
```

### Firewall checklist

- LXC → Palworld host TCP `RCON_PORT` (default 25575)
- LXC → internet TCP 443 (Discord API / gateway)
- Do **not** expose RCON to the public internet; keep it LAN-only or firewalled

## Docker (optional)

```bash
docker build -t palworld-discord-bot .
docker run --env-file .env --restart unless-stopped palworld-discord-bot
```

## Tests

```bash
pip install -r requirements.txt pytest
pytest -q
```

## Notes

- Discord rate-limits channel renames aggressively. The bot skips renames when nothing changed; if a rename is rate-limited it retries on the next poll.
- Pocketpair has also shipped a REST API for Palworld; this project intentionally uses **RCON** as requested.
- Prefer a dedicated voice or text channel used only for status so renames are not disruptive.
