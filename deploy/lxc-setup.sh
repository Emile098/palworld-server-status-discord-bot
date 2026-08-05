#!/usr/bin/env bash
# Install the Palworld Discord status bot inside a Debian/Ubuntu Proxmox LXC.
# Run as root inside the container.
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/palworld-discord-bot}"
SERVICE_USER="${SERVICE_USER:-palbot}"
REPO_SRC="${REPO_SRC:-}"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this script as root inside the LXC." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  python3 \
  python3-venv \
  python3-pip \
  ca-certificates \
  git

if ! id -u "$SERVICE_USER" >/dev/null 2>&1; then
  useradd --system --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$SERVICE_USER"
fi

mkdir -p "$APP_DIR"

if [[ -n "$REPO_SRC" ]]; then
  # Fresh clone from git URL
  if [[ ! -d "$APP_DIR/.git" ]]; then
    git clone "$REPO_SRC" "$APP_DIR"
  fi
elif [[ -f "./requirements.txt" && -d "./palstatus" ]]; then
  # Copy from the directory this script was run from (e.g. uploaded release)
  rsync -a --exclude '.venv' --exclude '.git' --exclude '.env' ./ "$APP_DIR/"
else
  echo "Set REPO_SRC=https://github.com/you/repo.git or run from the project root." >&2
  exit 1
fi

cd "$APP_DIR"
python3 -m venv .venv
.venv/bin/pip install --upgrade pip
.venv/bin/pip install -r requirements.txt

if [[ ! -f .env ]]; then
  cp .env.example .env
  echo "Created $APP_DIR/.env — edit it with your Discord + RCON settings."
fi

chown -R "$SERVICE_USER:$SERVICE_USER" "$APP_DIR"

install -m 644 deploy/palworld-discord-bot.service /etc/systemd/system/palworld-discord-bot.service
systemctl daemon-reload
systemctl enable palworld-discord-bot.service

echo
echo "Install complete."
echo "1) Edit $APP_DIR/.env"
echo "2) systemctl start palworld-discord-bot"
echo "3) journalctl -u palworld-discord-bot -f"
