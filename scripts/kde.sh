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
# Also sets the desktop wallpaper to a slideshow of $WALLPAPER_DIR (the
# wallpapers repo cloned by bootstrap) on every screen. That lives in
# plasma-org.kde.plasma.desktop-appletsrc under per-machine containment IDs,
# so it is done through Plasma's scripting API instead of kde/settings.
#
# --dry-run prints the keys that would change (doubles as a drift check).
# Does nothing (successfully) when Plasma's config tools are not installed.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

SETTINGS="$REPO_ROOT/kde/settings"

# Seconds between wallpaper changes in the slideshow.
SLIDESHOW_INTERVAL=60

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

# slideshow_script APPLY: print a Plasma script that, for every desktop
# (one per screen), compares the wallpaper with the wanted slideshow and, if
# APPLY is "true", sets it. It prints one line per desktop that differs.
slideshow_script() {
  local apply="$1"
  cat <<JS
var apply = $apply;
var wantPath = "file://$WALLPAPER_DIR/";
var wantInterval = "$SLIDESHOW_INTERVAL";
desktops().forEach(function (d) {
  d.currentConfigGroup = ["Wallpaper", "org.kde.slideshow", "General"];
  var path = String(d.readConfig("SlidePaths"));
  var interval = String(d.readConfig("SlideInterval"));
  if (d.wallpaperPlugin == "org.kde.slideshow" && path == wantPath && interval == wantInterval) {
    return;
  }
  print("screen " + d.screen + ": " + d.wallpaperPlugin + " -> slideshow of " + wantPath + " every " + wantInterval + "s\n");
  if (apply) {
    d.wallpaperPlugin = "org.kde.slideshow";
    d.currentConfigGroup = ["Wallpaper", "org.kde.slideshow", "General"];
    d.writeConfig("SlidePaths", wantPath);
    d.writeConfig("SlideInterval", wantInterval);
  }
});
JS
}

# apply_wallpaper: point every screen's wallpaper at the slideshow. Skipped
# (with a note) when the wallpapers repo or a running Plasma session is missing.
apply_wallpaper() {
  local apply=true out line
  ((DRY_RUN)) && apply=false
  if [[ ! -d $WALLPAPER_DIR ]]; then
    info "wallpaper: $WALLPAPER_DIR missing (bootstrap clones it); skipping"
    return 0
  fi
  # evaluateScript returns whatever the script print()s.
  if ! out="$(qdbus org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript \
    "$(slideshow_script "$apply")" 2>/dev/null)"; then
    info "wallpaper: no running Plasma session; skipping"
    return 0
  fi
  if [[ -z ${out//[[:space:]]/} ]]; then
    info "wallpaper: slideshow already set"
    return 0
  fi
  # One line per screen that differs, indented like the other changes.
  while IFS= read -r line; do
    [[ -n $line ]] && info "wallpaper $line"
  done <<<"$out"
  ((DRY_RUN)) && printf '[dry-run] wallpaper left unchanged\n'
  return 0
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
  apply_wallpaper
}

main "$@"
