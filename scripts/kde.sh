#!/usr/bin/env bash
# kde.sh - apply the curated KDE Plasma settings from kde/settings.
#
# Usage: ./setup kde [--dry-run]
#
# Reads kde/settings (format described in that file), compares each key with
# the current value via kreadconfig6, and writes only the ones that differ via
# kwriteconfig6. Keys not listed are never touched, so KDE's volatile state
# (window sizes, recent files, ...) stays out of the repo.
#
# --dry-run prints the keys that would change (doubles as a drift check).
# Does nothing (successfully) when Plasma's config tools are not installed.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SETTINGS="$REPO_ROOT/kde/settings"

# Files that got at least one write, so their owning service can reload.
declare -A CHANGED_FILES=()

# parse_args ARGS...: handle --dry-run; reject anything else.
parse_args() {
  while (($#)); do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      *) die "unknown argument: $1" ;;
    esac
    shift
  done
}

# apply_key FILE GROUPS KEY VALUE: set one key if it differs. GROUPS is the
# nested group path joined by newlines (one --group flag per level).
apply_key() {
  local file="$1" groups="$2" key="$3" value="$4" current
  local group_args=() g
  while IFS= read -r g; do
    group_args+=(--group "$g")
  done <<<"$groups"

  current="$(kreadconfig6 --file "$file" "${group_args[@]}" --key "$key")"
  [[ $current == "$value" ]] && return 0

  # Human-readable location, e.g. powerdevilrc [AC][SuspendAndShutdown] Key
  info "$file [${groups//$'\n'/][}] $key: '${current}' -> '${value}'"
  run kwriteconfig6 --file "$file" "${group_args[@]}" --key "$key" "$value"
  CHANGED_FILES[$file]=1
}

# apply_settings: walk kde/settings, tracking the current [file][group...]
# header and applying each Key=Value line under it.
apply_settings() {
  local line file="" groups="" header key value
  while IFS= read -r line || [[ -n $line ]]; do
    # Skip blank lines and comments.
    [[ -z ${line//[[:space:]]/} || $line == \#* ]] && continue

    if [[ $line == \[*\] ]]; then
      # "[a][b][c]" -> strip outer brackets, split on "][" into lines.
      header="${line#[}"
      header="${header%]}"
      header="${header//][/$'\n'}"
      file="${header%%$'\n'*}"
      # Everything after the first line is the group path ("" if none).
      if [[ $header == *$'\n'* ]]; then
        groups="${header#*$'\n'}"
      else
        die "$SETTINGS: header '$line' names a file but no group"
      fi
      continue
    fi

    [[ -n $file ]] || die "$SETTINGS: key before any [file][group] header: $line"
    [[ $line == *=* ]] || die "$SETTINGS: expected Key=Value, got: $line"
    key="${line%%=*}"
    value="${line#*=}"
    apply_key "$file" "$groups" "$key" "$value"
  done <"$SETTINGS"
}

# reload_services: tell running services to re-read files that changed.
# Files without an entry here take effect at next login or app restart.
reload_services() {
  ((DRY_RUN)) && return 0
  if [[ -n ${CHANGED_FILES[powerdevilrc]:-} ]]; then
    # PowerDevil only reads its config at startup unless asked.
    dbus-send --session --dest=org.kde.Solid.PowerManagement \
      /org/kde/Solid/PowerManagement \
      org.kde.Solid.PowerManagement.reparseConfiguration 2>/dev/null ||
      warn "could not reach PowerDevil; power settings apply at next login"
  fi
}

main() {
  parse_args "$@"
  echo "KDE settings"
  if ! command -v kwriteconfig6 >/dev/null; then
    info "kwriteconfig6 not found (no Plasma 6 here); skipping"
    return 0
  fi
  apply_settings
  ((${#CHANGED_FILES[@]})) || info "all settings already applied"
  reload_services
}

main "$@"
