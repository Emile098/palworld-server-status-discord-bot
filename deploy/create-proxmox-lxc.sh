#!/usr/bin/env bash
# Create a ready-to-use Proxmox LXC with the Palworld Discord status bot,
# then launch an on-screen config wizard in this terminal.
#
# One command (from a clone on the Proxmox host):
#   ./install.sh
#
# Or:
#   ./deploy/create-proxmox-lxc.sh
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

# --- defaults ---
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
USE_LOCAL_TREE="${USE_LOCAL_TREE:-auto}"
APP_DIR="/opt/palworld-discord-bot"
RUN_WIZARD="${RUN_WIZARD:-1}"
START_BOT="${START_BOT:-0}"

usage() {
  cat <<'EOF'
Usage: create-proxmox-lxc.sh [options]

Creates a Debian 12 LXC, installs the Discord/RCON status bot, then opens
an interactive setup wizard in this terminal (token, channel, RCON, …).

One command:
  ./install.sh
  ./deploy/create-proxmox-lxc.sh

Options:
  --ctid ID              Container ID (auto-picks a free ID from 120+ if omitted)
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
  --no-wizard            Skip the interactive config wizard
  --start-bot            Start bot without wizard (needs a real .env already)
  -h, --help             Show this help
EOF
}

next_free_ctid() {
  local id=120
  while pct status "$id" >/dev/null 2>&1; do
    id=$((id + 1))
    if [[ "$id" -gt 999999 ]]; then
      echo "No free CTID found." >&2
      return 1
    fi
  done
  echo "$id"
}

# Active storages that can hold an LXC rootfs (rootdir content).
list_rootfs_storages() {
  pvesm status -content rootdir 2>/dev/null | awk 'NR > 1 && $2 != "disabled" && $3 == "active" { print $1 }'
}

random_password() {
  # Avoid `tr </dev/urandom | head` — that exits 141 under `set -o pipefail`.
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 10
    return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import secrets; print(secrets.token_hex(10))'
    return 0
  fi
  # Last resort: read bytes without a SIGPIPE pipefail trap
  dd if=/dev/urandom bs=16 count=1 status=none 2>/dev/null | od -An -tx1 | tr -d ' \n' | cut -c1-20
}

pick_storage_interactive() {
  local -a storages=()
  local line choice default_idx=1 i

  mapfile -t storages < <(list_rootfs_storages)
  if [[ "${#storages[@]}" -eq 0 ]]; then
    return 1
  fi

  # Prefer local-lvm when present
  for i in "${!storages[@]}"; do
    if [[ "${storages[$i]}" == "local-lvm" ]]; then
      default_idx=$((i + 1))
      break
    fi
  done

  if [[ ! -t 0 ]]; then
    STORAGE="${storages[$((default_idx - 1))]}"
    return 0
  fi

  echo
  echo "Select storage for the LXC root disk:"
  for i in "${!storages[@]}"; do
    local mark=" "
    [[ $((i + 1)) -eq "$default_idx" ]] && mark="*"
    printf "  %s %2d) %s\n" "$mark" "$((i + 1))" "${storages[$i]}"
  done
  echo
  printf "Storage number [%d]: " "$default_idx"
  read -r choice || true
  if [[ -z "${choice:-}" ]]; then
    choice="$default_idx"
  fi
  if ! [[ "$choice" =~ ^[0-9]+$ ]] || [[ "$choice" -lt 1 || "$choice" -gt "${#storages[@]}" ]]; then
    echo "Invalid selection: ${choice:-}" >&2
    return 1
  fi
  STORAGE="${storages[$((choice - 1))]}"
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
    --no-wizard) RUN_WIZARD=0; shift ;;
    --start-bot) START_BOT=1; RUN_WIZARD=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$CTID" ]]; then
  CTID="$(next_free_ctid)"
  echo "==> Auto-selected free CTID: $CTID"
fi

if pct status "$CTID" >/dev/null 2>&1; then
  echo "Container $CTID already exists. Choose another CTID or destroy it first:" >&2
  echo "  pct stop $CTID && pct destroy $CTID" >&2
  exit 1
fi

echo "==> Proxmox host: $(hostname)"
command -v pveversion >/dev/null && pveversion || true
echo "==> Available storage:"
pvesm status || true

if [[ -z "$STORAGE" ]]; then
  if ! pick_storage_interactive; then
    echo "Could not select storage. Pass --storage local-lvm (or your storage id)." >&2
    echo "Example:" >&2
    echo "  bash -c \"\$(curl -fsSL https://raw.githubusercontent.com/Emile098/palworld-server-status-discord-bot/main/install.sh)\" bash --storage local-lvm" >&2
    exit 1
  fi
fi

# Validate chosen storage exists and is active
if ! pvesm status 2>/dev/null | awk -v s="$STORAGE" 'NR > 1 && $1 == s && $3 == "active" { found=1 } END { exit !found }'; then
  echo "Storage '$STORAGE' not found or not active. Use --storage <name>." >&2
  pvesm status || true
  exit 1
fi

echo "==> Using storage: $STORAGE | bridge: $BRIDGE | ip: $IP_CONFIG"

if [[ -z "$PASSWORD" ]]; then
  PASSWORD="$(random_password)"
  if [[ -z "$PASSWORD" || "${#PASSWORD}" -lt 8 ]]; then
    echo "Failed to generate a root password." >&2
    exit 1
  fi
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
pct exec "$CTID" -- bash -c "chmod +x '$APP_DIR/deploy/'*.sh && cd '$APP_DIR' && ./deploy/lxc-setup.sh"

pct exec "$CTID" -- bash -c "chmod 600 '$APP_DIR/.env'; chown palbot:palbot '$APP_DIR/.env'"

if [[ "$START_BOT" == "1" ]]; then
  echo "==> Starting bot service"
  pct exec "$CTID" -- systemctl start palworld-discord-bot
fi

IP_ADDR="$(pct exec "$CTID" -- bash -c "hostname -I 2>/dev/null | awk '{print \$1}'" || true)"

cat <<EOF

============================================================
LXC ready: CTID=$CTID  hostname=$HOSTNAME
Storage=$STORAGE  bridge=$BRIDGE  ip=$IP_CONFIG
${IP_ADDR:+Detected address: $IP_ADDR}
Root password: $PASSWORD
$([ "$GENERATED_PASSWORD" -eq 1 ] && echo "(generated — save this)" || true)
============================================================
EOF

if [[ "$RUN_WIZARD" == "1" ]]; then
  if [[ ! -t 0 ]]; then
    echo
    echo "No interactive TTY detected — skipping wizard."
    echo "Configure later with:"
    echo "  pct enter $CTID"
    echo "  palbot-configure"
    exit 0
  fi
  echo
  echo "==> Launching on-screen setup wizard (Ctrl+C to cancel)"
  echo "    You can re-run it anytime: pct enter $CTID  →  palbot-configure"
  echo
  sleep 1
  # Keep stdin/stdout attached so prompts work in this terminal
  pct exec "$CTID" -- /usr/local/bin/palbot-configure
else
  echo
  echo "Wizard skipped. Configure later with:"
  echo "  pct enter $CTID"
  echo "  palbot-configure"
fi
