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

One script on the **Proxmox host** creates a Debian 12 LXC, installs Python, the bot, systemd, and a starter `.env`. You only edit secrets and start it.

### 1. On the Proxmox host

```bash
git clone https://github.com/Emile098/palworld-server-status-discord-bot.git
cd palworld-server-status-discord-bot
# until merged to main, use the PR branch:
# git checkout cursor/palworld-discord-rcon-status-9241
chmod +x deploy/create-proxmox-lxc.sh
./deploy/create-proxmox-lxc.sh --ctid 120
```

Useful options:

```bash
./deploy/create-proxmox-lxc.sh --ctid 120 \
  --bridge vmbr0 \
  --ip ip=192.168.1.80/24,gw=192.168.1.1 \
  --storage local-lvm \
  --memory 512
```

The script downloads a Debian 12 template if needed, creates an unprivileged CT (512 MB RAM / 4 GB disk by default), copies this repo in, runs the installer, and enables `palworld-discord-bot.service`.

### 2. Only remaining step — edit `.env`

```bash
pct enter 120
palbot-configure
```

`palbot-configure` opens `/opt/palworld-discord-bot/.env`, then restarts the bot.

Fill in at least:

- `DISCORD_BOT_TOKEN`
- `DISCORD_CHANNEL_ID`
- `RCON_HOST`
- `RCON_PASSWORD`

### 3. Verify

```bash
systemctl status palworld-discord-bot
journalctl -u palworld-discord-bot -f
```

### Manual install (existing LXC)

If you already have a Debian/Ubuntu container:

```bash
./deploy/lxc-setup.sh
nano /opt/palworld-discord-bot/.env
systemctl start palworld-discord-bot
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
