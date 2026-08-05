#!/usr/bin/env bash
# One-command Proxmox install for the Palworld Discord status bot.
#
# On your Proxmox VE host (as root):
#
#   curl -fsSL https://raw.githubusercontent.com/Emile098/palworld-server-status-discord-bot/main/install.sh | bash
#
# Or from a local clone:
#
#   ./install.sh
#   ./install.sh --ctid 120 --ip ip=192.168.1.80/24,gw=192.168.1.1
#
# This creates the LXC, installs everything, then opens a terminal config wizard.
set -euo pipefail

REPO_URL="${REPO_URL:-https://github.com/Emile098/palworld-server-status-discord-bot.git}"
REPO_BRANCH="${REPO_BRANCH:-main}"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run as root on the Proxmox host." >&2
  exit 1
fi

if ! command -v pct >/dev/null 2>&1; then
  echo "pct not found — this must run on a Proxmox VE host." >&2
  exit 1
fi

resolve_repo_root() {
  local src="${BASH_SOURCE[0]:-}"
  if [[ -n "$src" && -f "$src" ]]; then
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

# Must not exec when ROOT lives in a temp clone — EXIT trap would delete it mid-run.
set +e
"$ROOT/deploy/create-proxmox-lxc.sh" "$@"
code=$?
set -e
trap - EXIT
cleanup
exit "$code"
