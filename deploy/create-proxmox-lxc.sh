#!/usr/bin/env bash
# Create a ready-to-use Proxmox LXC with the Palworld Discord status bot installed.
# Run as root on the Proxmox VE HOST (not inside a container).
#
# Typical usage (from a clone of this repo on the Proxmox host):
#   ./deploy/create-proxmox-lxc.sh --ctid 120
#
# After it finishes you only need to edit .env and start the service:
#   pct enter 120
#   palbot-configure
set -euo pipefail

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run this script as root on the Proxmox host." >&2
  exit 1
fi

if ! command -v pct >/dev/null 2>&1; then
  echo "pct not found. This script must run on a Proxmox VE host." >&2
  exit 1
fi

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# --- defaults (override with env vars or flags) ---
CTID="${CTID:-}"
HOSTNAME="${HOSTNAME:-palworld-discord-bot}"
STORAGE="${STORAGE:-}"
TEMPLATE_STORAGE="${TEMPLATE_STORAGE:-local}"
MEMORY="${MEMORY:-512}"
SWAP="${SWAP:-512}"
CORES="${CORES:-1}"
DISK_GB="${DISK_GB:-4}"
BRIDGE="${BRIDGE:-vmbr0}"
IP_CONFIG="${IP_CONFIG:-ip=dhcp}"
UNPRIVILEGED="${UNPRIVILEGED:-1}"
ONBOOT="${ONBOOT:-1}"
PASSWORD="${PASSWORD:-}"
SSH_KEYS="${SSH_KEYS:-}"
REPO_URL="${REPO_URL:-https://github.com/Emile098/palworld-server-status-discord-bot.git}"
REPO_BRANCH="${REPO_BRANCH:-main}"
# Prefer packing the local checkout into the CT (works before/without GitHub merge)
USE_LOCAL_TREE="${USE_LOCAL_TREE:-auto}"
APP_DIR="/opt/palworld-discord-bot"
START_BOT="${START_BOT:-0}"

usage() {
  cat <<'EOF'
Usage: create-proxmox-lxc.sh [options]

Creates a Debian 12 LXC, installs Python + the Discord/RCON status bot,
enables the systemd service, and writes a starter .env you only need to edit.

Options:
  --ctid ID              Container ID (required unless CTID env is set)
  --hostname NAME        Default: palworld-discord-bot
  --storage NAME         Rootfs storage (auto-detected if omitted)
  --template-storage S   Where to download the template (default: local)
  --memory MB            Default: 512
  --swap MB              Default: 512
  --cores N              Default: 1
  --disk GB              Default: 4
  --bridge NAME          Default: vmbr0
  --ip CONFIG            Default: ip=dhcp
                         Static example: ip=192.168.1.80/24,gw=192.168.1.1
  --password PASS        Root password (random if omitted)
  --ssh-keys FILE        Authorized keys file for root
  --repo URL             Git repo (only if not using local tree)
  --branch NAME          Git branch (default: main)
  --from-git             Force install via git clone instead of local files
  --start-bot            Start the bot immediately after install
  -h, --help             Show this help

Environment variables with the same names (CTID, HOSTNAME, STORAGE, ...) also work.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ctid) CTID="$2"; shift 2 ;;
    --hostname) HOSTNAME="$2"; shift 2 ;;
    --storage) STORAGE="$2"; shift 2 ;;
    --template-storage) TEMPLATE_STORAGE="$2"; shift 2 ;;
    --memory) MEMORY="$2"; shift 2 ;;
    --swap) SWAP="$2"; shift 2 ;;
    --cores) CORES="$2"; shift 2 ;;
    --disk) DISK_GB="$2"; shift 2 ;;
    --bridge) BRIDGE="$2"; shift 2 ;;
    --ip) IP_CONFIG="$2"; shift 2 ;;
    --password) PASSWORD="$2"; shift 2 ;;
    --ssh-keys) SSH_KEYS="$2"; shift 2 ;;
    --repo) REPO_URL="$2"; shift 2 ;;
    --branch) REPO_BRANCH="$2"; shift 2 ;;
    --from-git) USE_LOCAL_TREE=0; shift ;;
    --start-bot) START_BOT=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$CTID" ]]; then
  echo "--ctid is required (example: --ctid 120)" >&2
  exit 1
fi

if pct status "$CTID" >/dev/null 2>&1; then
  echo "Container $CTID already exists. Choose another CTID or destroy it first:" >&2
  echo "  pct stop $CTID && pct destroy $CTID" >&2
  exit 1
fi

if [[ -z "$STORAGE" ]]; then
  STORAGE="$(pvesm status -content rootdir 2>/dev/null | awk 'NR>1 {print $1; exit}')"
  if [[ -z "$STORAGE" ]]; then
    STORAGE="$(pvesm status 2>/dev/null | awk 'NR>1 {print $1; exit}')"
  fi
fi
if [[ -z "$STORAGE" ]]; then
  echo "Could not auto-detect storage. Pass --storage local-lvm (or your storage id)." >&2
  exit 1
fi

if [[ -z "$PASSWORD" ]]; then
  PASSWORD="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20)"
  GENERATED_PASSWORD=1
else
  GENERATED_PASSWORD=0
fi

if [[ "$USE_LOCAL_TREE" == "auto" ]]; then
  if [[ -f "$REPO_ROOT/requirements.txt" && -d "$REPO_ROOT/palstatus" ]]; then
    USE_LOCAL_TREE=1
  else
    USE_LOCAL_TREE=0
  fi
fi

echo "==> Updating template list"
pveam update >/dev/null || true

TEMPLATE_NAME="$(
  pveam available -section system 2>/dev/null \
    | awk '/debian-12-standard_.*_amd64\.tar\.(zst|xz)$/ {print $NF}' \
    | sort -V \
    | tail -1
)"
if [[ -z "$TEMPLATE_NAME" ]]; then
  TEMPLATE_NAME="$(
    pveam available 2>/dev/null \
      | awk '/debian-12-standard_.*_amd64\.tar\.(zst|xz)$/ {print $NF}' \
      | sort -V \
      | tail -1
  )"
fi
if [[ -z "$TEMPLATE_NAME" ]]; then
  echo "Could not find a debian-12-standard amd64 template via pveam." >&2
  exit 1
fi

if ! pveam list "$TEMPLATE_STORAGE" 2>/dev/null | grep -Fq "$TEMPLATE_NAME"; then
  echo "==> Downloading template $TEMPLATE_NAME to $TEMPLATE_STORAGE"
  pveam download "$TEMPLATE_STORAGE" "$TEMPLATE_NAME"
else
  echo "==> Template already present: $TEMPLATE_NAME"
fi

CREATE_ARGS=(
  "$CTID" "${TEMPLATE_STORAGE}:vztmpl/${TEMPLATE_NAME}"
  --hostname "$HOSTNAME"
  --memory "$MEMORY"
  --swap "$SWAP"
  --cores "$CORES"
  --rootfs "${STORAGE}:${DISK_GB}"
  --net0 "name=eth0,bridge=${BRIDGE},${IP_CONFIG}"
  --unprivileged "$UNPRIVILEGED"
  --onboot "$ONBOOT"
  --ostype debian
  --password "$PASSWORD"
  --start 0
)

if [[ -n "$SSH_KEYS" ]]; then
  CREATE_ARGS+=(--ssh-public-keys "$SSH_KEYS")
fi

echo "==> Creating LXC $CTID ($HOSTNAME) on storage $STORAGE"
pct create "${CREATE_ARGS[@]}"

echo "==> Starting container"
pct start "$CTID"

echo "==> Waiting for network inside CT $CTID"
for _ in $(seq 1 60); do
  if pct exec "$CTID" -- bash -c 'getent hosts deb.debian.org >/dev/null 2>&1 || ping -c1 -W1 1.1.1.1 >/dev/null 2>&1'; then
    break
  fi
  sleep 2
done

echo "==> Installing base packages"
pct exec "$CTID" -- bash -c '
  set -euo pipefail
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends \
    ca-certificates curl git python3 python3-venv python3-pip rsync nano
'

echo "==> Shipping bot into container"
pct exec "$CTID" -- bash -c "rm -rf '$APP_DIR'; mkdir -p '$APP_DIR'"

if [[ "$USE_LOCAL_TREE" == "1" ]]; then
  echo "    (using local tree: $REPO_ROOT)"
  TMP_TAR="$(mktemp /tmp/palbot-XXXXXX.tar.gz)"
  tar -C "$REPO_ROOT" \
    --exclude '.venv' \
    --exclude '.git' \
    --exclude '.env' \
    --exclude '__pycache__' \
    --exclude '.pytest_cache' \
    --exclude '*.pyc' \
    -czf "$TMP_TAR" .
  pct push "$CTID" "$TMP_TAR" /tmp/palbot-src.tar.gz
  rm -f "$TMP_TAR"
  pct exec "$CTID" -- bash -c "tar -xzf /tmp/palbot-src.tar.gz -C '$APP_DIR' && rm -f /tmp/palbot-src.tar.gz"
else
  echo "    (git clone $REPO_URL branch $REPO_BRANCH)"
  pct exec "$CTID" -- bash -c \
    "git clone --depth 1 --branch '$REPO_BRANCH' '$REPO_URL' '$APP_DIR'"
fi

echo "==> Running in-container installer"
pct exec "$CTID" -- bash -c "chmod +x '$APP_DIR/deploy/lxc-setup.sh' && cd '$APP_DIR' && ./deploy/lxc-setup.sh"

pct exec "$CTID" -- bash -c "cat > /etc/motd <<'MOTD'

Palworld Discord Status Bot LXC
================================
1) Edit config:  nano /opt/palworld-discord-bot/.env
2) Start bot:    systemctl start palworld-discord-bot
3) Follow logs:  journalctl -u palworld-discord-bot -f

Or just run:     palbot-configure

MOTD
chmod 600 '$APP_DIR/.env'
chown palbot:palbot '$APP_DIR/.env'
"

if [[ "$START_BOT" == "1" ]]; then
  echo "==> Starting bot service"
  pct exec "$CTID" -- systemctl start palworld-discord-bot
else
  echo "==> Bot installed and enabled; waiting for you to edit .env before start"
fi

IP_ADDR="$(pct exec "$CTID" -- bash -c "hostname -I 2>/dev/null | awk '{print \$1}'" || true)"

cat <<EOF

============================================================
LXC ready: CTID=$CTID  hostname=$HOSTNAME
Storage=$STORAGE  bridge=$BRIDGE  ip=$IP_CONFIG
${IP_ADDR:+Detected address: $IP_ADDR}
Root password: $PASSWORD
$([ "$GENERATED_PASSWORD" -eq 1 ] && echo "(generated — save this)" || true)

Only remaining step:

  pct enter $CTID
  palbot-configure

That opens /opt/palworld-discord-bot/.env, then starts the bot.

Required values:
  DISCORD_BOT_TOKEN
  DISCORD_CHANNEL_ID
  RCON_HOST
  RCON_PASSWORD
============================================================
EOF
