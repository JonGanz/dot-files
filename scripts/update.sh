#!/usr/bin/env bash
# update.sh - upgrade everything this repo manages, then refresh links.
#
# Usage: ./setup update [--dry-run]
#
# Updates the flake lock (new nixpkgs), upgrades the Nix profile, upgrades
# native packages and flatpaks, then runs `link`. On NixOS it rebuilds the
# system for the current hostname instead of touching a Nix profile.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() {
  sed -n '2,/^set -e/p' "${BASH_SOURCE[0]}" | sed -e '$d' -e 's/^# \{0,1\}//'
  exit "${1:-0}"
}

# fix_hex_autostart: point Hex's login autostart entry at the `hex` command.
# Hex writes the entry itself with its own executable path, which under Nix is
# the unwrapped /nix/store/...-hex-<ver>/bin/.hex-wrapped: it misses the PATH
# the wrapper adds (wl-clipboard, wtype, ffmpeg) and breaks once an update and
# garbage collection remove that store path. Keeps the arguments (e.g. "start").
fix_hex_autostart() {
  local entry="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/anomaly.hex.desktop"
  # Only rewrite an Exec= line that names a Nix store path; anything else
  # (already fixed, or a non-Nix install) is left alone.
  [[ -f $entry ]] && grep -q '^Exec=/nix/store/[^ ]*/bin/[^ ]*hex' "$entry" || return 0
  echo "Hex autostart: Exec -> hex (stable wrapper instead of a store path)"
  run sed -i 's|^Exec=/nix/store/[^ ]*/bin/[^ ]*|Exec=hex|' "$entry"
}

main() {
  while (($#)); do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      -h | --help) usage ;;
      *) usage 1 ;;
    esac
    shift
  done
  load_local_env

  case "$(detect_distro)" in
    nixos)
      run nix_cmd flake update --flake "$REPO_ROOT"
      run sudo nixos-rebuild switch --flake "$REPO_ROOT#$(hostname)"
      ;;
    ubuntu)
      run nix_cmd flake update --flake "$REPO_ROOT"
      run nix_cmd profile upgrade --all
      run sudo apt-get update
      run sudo apt-get upgrade -y
      ;;
    arch)
      run nix_cmd flake update --flake "$REPO_ROOT"
      run nix_cmd profile upgrade --all
      run sudo pacman -Syu --noconfirm
      ;;
    *) die "unsupported distro" ;;
  esac

  # Flatpaks exist only where GUI apps were installed.
  if command -v flatpak >/dev/null; then
    run flatpak update -y --noninteractive
  fi

  # tmux plugins: pull the ~/projects checkouts bootstrap cloned.
  sync_tmux_plugins pull

  # Wallpapers: pull only if bootstrap cloned them (i.e. a desktop machine).
  is_wsl || sync_wallpapers pull

  fix_hex_autostart

  if ((DRY_RUN)); then
    "$REPO_ROOT/scripts/link.sh" --dry-run
  else
    "$REPO_ROOT/scripts/link.sh"
  fi
}

main "$@"
