#!/usr/bin/env bash
# Install / refresh the Palworld Discord status bot inside a Debian/Ubuntu LXC.
# Run as root inside the container (also called by create-proxmox-lxc.sh).
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/palworld-discord-bot}"
SERVICE_USER="${SERVICE_USER:-palbot}"
REPO_SRC="${REPO_SRC:-}"
START_SERVICE="${START_SERVICE:-0}"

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
  # Install from the directory containing this script / project checkout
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
systemctl daemon-reload
systemctl enable palworld-discord-bot.service

chown -R "$SERVICE_USER:$SERVICE_USER" "$APP_DIR"

if [[ "$START_SERVICE" == "1" ]]; then
  systemctl restart palworld-discord-bot.service
fi

cat > /usr/local/bin/palbot-configure <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
ENV_FILE=/opt/palworld-discord-bot/.env
"${EDITOR:-nano}" "$ENV_FILE"
chown palbot:palbot "$ENV_FILE"
chmod 600 "$ENV_FILE"
systemctl restart palworld-discord-bot
systemctl --no-pager --full status palworld-discord-bot || true
echo
echo "Logs: journalctl -u palworld-discord-bot -f"
EOF
chmod 755 /usr/local/bin/palbot-configure

echo
echo "Install complete at $APP_DIR"
echo "Edit .env then start:"
echo "  nano $APP_DIR/.env"
echo "  systemctl start palworld-discord-bot"
echo "Or run: palbot-configure"
