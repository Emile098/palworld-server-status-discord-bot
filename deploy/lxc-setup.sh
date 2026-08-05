#!/usr/bin/env bash
# Install / refresh the Palworld Discord status bot inside a Debian/Ubuntu LXC.
# Run as root inside the container (also called by create-proxmox-lxc.sh).
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/palworld-discord-bot}"
SERVICE_USER="${SERVICE_USER:-palbot}"
REPO_SRC="${REPO_SRC:-}"
START_SERVICE="${START_SERVICE:-0}"
RUN_WIZARD="${RUN_WIZARD:-0}"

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
  git \
  rsync \
  nano

if ! id -u "$SERVICE_USER" >/dev/null 2>&1; then
  useradd --system --home-dir "$APP_DIR" --shell /usr/sbin/nologin "$SERVICE_USER"
fi

mkdir -p "$APP_DIR"

if [[ -n "$REPO_SRC" ]]; then
  if [[ -d "$APP_DIR/.git" ]]; then
    git -C "$APP_DIR" fetch --depth 1 origin
    git -C "$APP_DIR" checkout -f FETCH_HEAD
  else
    rm -rf "${APP_DIR:?}/"*
    git clone "$REPO_SRC" "$APP_DIR"
  fi
elif [[ -f "./requirements.txt" && -d "./palstatus" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  rsync -a --delete \
    --exclude '.venv' \
    --exclude '.git' \
    --exclude '.env' \
    --exclude '__pycache__' \
    --exclude '.pytest_cache' \
    "$SCRIPT_DIR/" "$APP_DIR/"
else
  echo "Set REPO_SRC=https://github.com/you/repo.git or run from the project tree." >&2
  exit 1
fi

cd "$APP_DIR"
python3 -m venv .venv
.venv/bin/pip install --upgrade pip
.venv/bin/pip install -r requirements.txt

if [[ ! -f .env ]]; then
  cp .env.example .env
fi
chmod 600 .env

install -m 644 deploy/palworld-discord-bot.service /etc/systemd/system/palworld-discord-bot.service
install -m 755 deploy/palbot-wizard.sh /usr/local/bin/palbot-configure
# Convenience alias
ln -sfn /usr/local/bin/palbot-configure /usr/local/bin/palbot-wizard

systemctl daemon-reload
systemctl enable palworld-discord-bot.service

chown -R "$SERVICE_USER:$SERVICE_USER" "$APP_DIR"

cat > /etc/motd <<'MOTD'

Palworld Discord Status Bot LXC
================================
Configure / start:   palbot-configure
Follow logs:         journalctl -u palworld-discord-bot -f

MOTD

if [[ "$START_SERVICE" == "1" ]]; then
  systemctl restart palworld-discord-bot.service
fi

echo
echo "Install complete at $APP_DIR"
echo "Run the setup wizard: palbot-configure"

if [[ "$RUN_WIZARD" == "1" ]]; then
  exec /usr/local/bin/palbot-configure
fi
