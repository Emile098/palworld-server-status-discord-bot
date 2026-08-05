#!/usr/bin/env bash
# One-command Proxmox install for the Palworld Discord status bot.
#
# On your Proxmox VE host shell (as root) — copy/paste this ONE line:
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/Emile098/palworld-server-status-discord-bot/main/install.sh)"
#
# With options:
#
#   bash -c "$(curl -fsSL https://raw.githubusercontent.com/Emile098/palworld-server-status-discord-bot/main/install.sh)" bash --ctid 120
#
# Creates the LXC, installs everything, then opens the terminal config wizard.
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/Emile098/palworld-server-status-discord-bot.git}"
REPO_BRANCH="${REPO_BRANCH:-main}"
INSTALL_URL="${INSTALL_URL:-https://raw.githubusercontent.com/Emile098/palworld-server-status-discord-bot/${REPO_BRANCH}/install.sh}"

ONE_LINER="bash -c \"\$(curl -fsSL ${INSTALL_URL})\""

if [[ "$(id -u)" -ne 0 ]]; then
  echo "ERROR: Run as root on the Proxmox HOST (node shell), not inside a VM/LXC." >&2
  exit 1
fi

if ! command -v pct >/dev/null 2>&1; then
  cat <<EOF >&2
ERROR: pct not found. This must run on the Proxmox VE HOST shell.

Open the node Shell in the Proxmox UI (Datacenter → your node → Shell),
then run:

  ${ONE_LINER}
EOF
  exit 1
fi

# curl|bash steals stdin. Re-launch via bash -c so the wizard can prompt.
want_wizard=1
for arg in "$@"; do
  case "$arg" in
    --no-wizard|--start-bot) want_wizard=0 ;;
  esac
done

if [[ "$want_wizard" -eq 1 && ! -t 0 && "${PALBOT_REEXEC:-}" != "1" ]]; then
  echo "==> Detected curl|bash (no TTY). Re-launching so the wizard can use your keyboard..."
  echo "    Prefer this form next time:"
  echo "    ${ONE_LINER}"
  echo
  if ! command -v curl >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq curl ca-certificates >/dev/null
  fi
  # Re-download and run with a real stdin (terminal). Pass flags after dummy $0.
  exec env PALBOT_REEXEC=1 bash -c "$(curl -fsSL "$INSTALL_URL")" bash "$@"
fi

if [[ "$want_wizard" -eq 1 && ! -t 0 ]]; then
  cat <<EOF >&2
ERROR: still no terminal on stdin after re-launch.
Run this from an interactive Proxmox node Shell:

  ${ONE_LINER}
EOF
  exit 1
fi

resolve_repo_root() {
  local src="${BASH_SOURCE[0]:-}"
  # When launched via: bash -c "$(curl ...)", BASH_SOURCE is not a real file.
  if [[ -n "$src" && "$src" != "bash" && "$src" != "-bash" && -f "$src" ]]; then
    local here
    here="$(cd "$(dirname "$(readlink -f "$src")")" && pwd)"
    if [[ -f "$here/deploy/create-proxmox-lxc.sh" && -d "$here/palstatus" ]]; then
      echo "$here"
      return 0
    fi
  fi
  return 1
}

ROOT="$(resolve_repo_root || true)"
CLEANUP_DIR=""

if [[ -z "$ROOT" ]]; then
  if ! command -v git >/dev/null 2>&1; then
    echo "==> Installing git"
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq git >/dev/null
  fi
  if ! command -v curl >/dev/null 2>&1; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -y -qq curl ca-certificates >/dev/null
  fi
  CLEANUP_DIR="$(mktemp -d /tmp/palbot-install-XXXXXX)"
  echo "==> Cloning $REPO_URL ($REPO_BRANCH) → $CLEANUP_DIR"
  git clone --depth 1 --branch "$REPO_BRANCH" "$REPO_URL" "$CLEANUP_DIR/repo"
  ROOT="$CLEANUP_DIR/repo"
fi

chmod +x "$ROOT/deploy/"*.sh "$ROOT/install.sh" 2>/dev/null || true

cleanup() {
  if [[ -n "${CLEANUP_DIR:-}" && -d "$CLEANUP_DIR" ]]; then
    rm -rf "$CLEANUP_DIR"
  fi
}
trap cleanup EXIT

echo "==> Palworld Discord Status Bot — one-command Proxmox install"
echo "    Host: $(hostname) | $(command -v pveversion >/dev/null && pveversion || echo 'pveversion n/a')"
echo "    Wizard will start after the LXC is built."
echo

set +e
"$ROOT/deploy/create-proxmox-lxc.sh" "$@"
code=$?
set -e
trap - EXIT
cleanup

if [[ "$code" -ne 0 ]]; then
  echo
  echo "ERROR: install failed (exit $code). No working container was finished." >&2
  echo "Check messages above. Then re-run:" >&2
  echo "  ${ONE_LINER}" >&2
  echo
  echo "List containers:  pct list" >&2
fi
exit "$code"
