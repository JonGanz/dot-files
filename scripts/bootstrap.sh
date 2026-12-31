#!/usr/bin/env bash
# bootstrap.sh - first-time (and repeatable) setup of this machine.
#
# Usage: ./setup bootstrap [--profile personal|work] [--cli-only] [--dry-run]
#
#   --profile   which Nix package set to install; remembered in local.env
#   --cli-only  skip GUI apps (implied inside WSL)
#   --dry-run   print what would run, change nothing
#
# Steps (each is idempotent): local.env, Nix, native packages, Nix profile,
# git identity, SSH key, pre-commit hook (gitleaks + lint), symlinks. On NixOS the packages come from
# `nixos-rebuild switch --flake .#<host>` (run that first), so the Nix, native
# package and Nix profile steps are skipped there.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

CLI_ONLY=0
DISTRO=""

usage() {
  sed -n '2,/^set -e/p' "${BASH_SOURCE[0]}" | sed -e '$d' -e 's/^# \{0,1\}//'
  exit "${1:-0}"
}

# write_local_env: create local.env, or update PROFILE in it if one is given.
# OVERLAY is left alone so a hand-edited path survives.
write_local_env() {
  echo "[1/8] machine config ($LOCAL_ENV)"
  if ((DRY_RUN)); then
    info "would set PROFILE=$PROFILE"
    return 0
  fi
  mkdir -p "$CONFIG_DIR"
  if [[ ! -f $LOCAL_ENV ]]; then
    {
      echo "# Machine-local settings for ./setup. Never committed."
      echo "PROFILE=$PROFILE"
      echo "# Private overlay repo, layered over this one (optional):"
      echo "OVERLAY=~/.config/setup-private"
    } >"$LOCAL_ENV"
  else
    # Rewrite just the PROFILE line.
    sed -i "s/^PROFILE=.*/PROFILE=$PROFILE/" "$LOCAL_ENV"
  fi
}

# install_nix: install Nix with the Determinate installer unless it's present.
# This pipes a remote script into sh, the installer's documented method;
# read it first at https://install.determinate.systems if that bothers you.
install_nix() {
  echo "[2/8] Nix"
  if command -v nix >/dev/null; then
    info "already installed"
    return 0
  fi
  run sh -c "curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install --no-confirm"
  # Make nix usable in this shell without logging out.
  if ((!DRY_RUN)); then
    # shellcheck disable=SC1091
    source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh
  fi
}

# collect_lists NAME: print package names from native/NAME.txt and
# native/NAME.<profile>.txt in every repo (so the overlay can add its own).
collect_lists() {
  local name="$1" root
  while IFS= read -r root; do
    read_list "$root/native/$name.txt"
    read_list "$root/native/$name.$PROFILE.txt"
  done < <(repo_roots)
}

# apt_add_repo NAME KEYURL KEYFILE LINE: add an apt repo idempotently. Downloads
# the signing key to KEYFILE (dearmored, unless KEYURL ends in .noarmor.gpg,
# which is already binary and is installed as is) and writes LINE (which must reference
# KEYFILE via signed-by) to /etc/apt/sources.list.d/NAME.list. Does nothing if
# the list file already exists.
apt_add_repo() {
  local name="$1" keyurl="$2" keyfile="$3" line="$4"
  local list="/etc/apt/sources.list.d/$name.list"
  if [[ -f $list ]]; then
    info "$name apt repo already present"
    return 0
  fi
  info "adding $name apt repo"
  run sudo install -d -m 0755 "$(dirname "$keyfile")"
  if [[ $keyurl == *.noarmor.gpg ]]; then
    run sh -c "curl -fsSL '$keyurl' | sudo tee '$keyfile' >/dev/null"
  else
    run sh -c "curl -fsSL '$keyurl' | sudo gpg --dearmor --yes -o '$keyfile'"
  fi
  run sh -c "echo '$line' | sudo tee '$list' >/dev/null"
}

# add_apt_repos: Docker's, WezTerm's and Tailscale's official apt repos (Ubuntu
# only), so docker-ce, wezterm and tailscale in native/apt-desktop.txt can be installed.
add_apt_repos() {
  # UBUNTU_CODENAME is the Ubuntu base even on derivatives such as Mint.
  local codename arch
  codename="$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")"
  arch="$(dpkg --print-architecture)"
  run sudo apt-get install -y ca-certificates curl gnupg
  apt_add_repo docker https://download.docker.com/linux/ubuntu/gpg \
    /etc/apt/keyrings/docker.gpg \
    "deb [arch=$arch signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $codename stable"
  apt_add_repo wezterm https://apt.fury.io/wez/gpg.key \
    /usr/share/keyrings/wezterm-fury.gpg \
    "deb [signed-by=/usr/share/keyrings/wezterm-fury.gpg] https://apt.fury.io/wez/ * *"
  # Tailscale ships its key already dearmored (.noarmor.gpg).
  apt_add_repo tailscale "https://pkgs.tailscale.com/stable/ubuntu/$codename.noarmor.gpg" \
    /usr/share/keyrings/tailscale-archive-keyring.gpg \
    "deb [signed-by=/usr/share/keyrings/tailscale-archive-keyring.gpg] https://pkgs.tailscale.com/stable/ubuntu $codename main"
}

# JetBrains Mono Nerd Font release to install on Ubuntu (no apt package).
FONT_VERSION="3.4.0"

# install_font_ubuntu: download the pinned JetBrainsMono Nerd Font into
# /usr/local/share/fonts. A .version marker file makes re-runs a no-op until
# FONT_VERSION changes.
install_font_ubuntu() {
  local dir="/usr/local/share/fonts/JetBrainsMono"
  local marker="$dir/.version" tmp url
  if [[ -f $marker && $(cat "$marker") == "$FONT_VERSION" ]]; then
    info "JetBrainsMono Nerd Font v$FONT_VERSION already installed"
    return 0
  fi
  url="https://github.com/ryanoasis/nerd-fonts/releases/download/v$FONT_VERSION/JetBrainsMono.zip"
  info "installing JetBrainsMono Nerd Font v$FONT_VERSION"
  run sudo apt-get install -y curl unzip fontconfig
  if ((DRY_RUN)); then
    info "would download $url to $dir and refresh the font cache"
    return 0
  fi
  tmp="$(mktemp -d)"
  curl -fsSL "$url" -o "$tmp/font.zip"
  sudo rm -rf "$dir"
  sudo mkdir -p "$dir"
  sudo unzip -oq "$tmp/font.zip" -d "$dir"
  sudo rm -f "$dir"/*.txt "$dir"/*.md
  echo "$FONT_VERSION" | sudo tee "$marker" >/dev/null
  rm -rf "$tmp"
  sudo fc-cache -f
}

# install_native: system packages, plus desktop packages and flatpaks unless
# --cli-only. The "-desktop" lists hold GUI apps and anything WSL gets from
# Windows instead (docker, fonts).
install_native() {
  echo "[3/8] native packages ($DISTRO)"
  local -a pkgs=() apps=()
  case "$DISTRO" in
    ubuntu)
      mapfile -t pkgs < <(collect_lists apt)
      # Third-party repos are for the desktop lists only (never on WSL).
      ((CLI_ONLY)) || add_apt_repos
      ((CLI_ONLY)) || mapfile -t -O "${#pkgs[@]}" pkgs < <(collect_lists apt-desktop)
      ((${#pkgs[@]})) && {
        run sudo apt-get update
        run sudo apt-get install -y "${pkgs[@]}"
      }
      ((CLI_ONLY)) || install_font_ubuntu
      ;;
    arch)
      mapfile -t pkgs < <(collect_lists pacman)
      ((CLI_ONLY)) || mapfile -t -O "${#pkgs[@]}" pkgs < <(collect_lists pacman-desktop)
      ((${#pkgs[@]})) && run sudo pacman -S --needed --noconfirm "${pkgs[@]}"
      ;;
  esac

  # Tailscale daemon: desktop only (WSL uses the Windows host's Tailscale).
  # enable --now is idempotent. Log in once by hand: sudo tailscale up
  if ((!CLI_ONLY)); then
    run sudo systemctl enable --now tailscaled
  fi

  # Flatpaks are desktop-only.
  if ((!CLI_ONLY)); then
    mapfile -t apps < <(collect_lists flatpak)
    if ((${#apps[@]})); then
      run flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
      run flatpak install -y --noninteractive flathub "${apps[@]}"
    fi
  fi
  return 0
}

# install_nix_profile: install (or refresh) the flake package set for PROFILE.
install_nix_profile() {
  echo "[4/8] Nix packages (profile: $PROFILE)"
  # The built environment is named setup-<profile>, and that name appears in
  # its store path, so grep the profile listing for it.
  if ! ((DRY_RUN)) && grep -q "setup-$PROFILE" < <(nix_cmd profile list 2>/dev/null); then
    info "already installed; upgrading"
    nix_cmd profile upgrade --all
  else
    run nix --extra-experimental-features 'nix-command flakes' \
      profile install "$REPO_ROOT#$PROFILE"
  fi
}

# setup_git_identity: write the untracked ~/.config/git/identity (name/email,
# asked interactively) if missing, and on WSL a ~/.config/git/platform file with
# the Windows-interop settings. Both are included by dotfiles/gitconfig.
setup_git_identity() {
  echo "[5/8] git identity"
  local dir="$HOME/.config/git" name email
  if is_wsl && [[ ! -f $dir/platform ]]; then
    if ((DRY_RUN)); then
      info "would write $dir/platform (WSL settings)"
    else
      mkdir -p "$dir"
      cp "$REPO_ROOT/dotfiles/gitconfig-wsl" "$dir/platform"
    fi
  fi
  if [[ -f $dir/identity ]]; then
    info "$dir/identity exists"
    return 0
  fi
  if ((DRY_RUN)); then
    info "would ask for name/email and write $dir/identity"
    return 0
  fi
  read -r -p "  git user.name: " name
  read -r -p "  git user.email: " email
  mkdir -p "$dir"
  printf '[user]\n\tname = %s\n\temail = %s\n' "$name" "$email" >"$dir/identity"
}

# setup_ssh_key: create the personal ed25519 key (the one dotfiles/ssh/config uses)
# if it does not exist yet, insisting on a passphrase.
setup_ssh_key() {
  echo "[6/8] SSH key"
  local key="$HOME/.ssh/id_ed25519_personal"
  if [[ -f $key ]]; then
    info "$key exists"
    return 0
  fi
  if ((DRY_RUN)); then
    info "would generate $key (passphrase required)"
    return 0
  fi
  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"
  while true; do
    # ssh-keygen prompts for the passphrase itself, so it never appears in
    # `ps` output. Afterwards we check the key really is encrypted: asking
    # for the public key with an empty passphrase succeeds only if it isn't.
    ssh-keygen -t ed25519 -C "$USER@$(hostname)" -f "$key"
    if ssh-keygen -y -P "" -f "$key" >/dev/null 2>&1; then
      warn "that key has no passphrase; discarding it. Please set one."
      rm -f "$key" "$key.pub"
    else
      break
    fi
  done
  info "public key (add it to GitHub etc.):"
  sed 's/^/    /' "$key.pub"
}

# install_hooks: pre-commit hook running gitleaks and lint, in every repo that exists.
install_hooks() {
  echo "[7/8] pre-commit hook (gitleaks, lint)"
  local root hook
  while IFS= read -r root; do
    [[ -d $root/.git ]] || continue
    hook="$root/.git/hooks/pre-commit"
    if ((DRY_RUN)); then
      info "would write $hook"
      continue
    fi
    cat >"$hook" <<'HOOK'
#!/usr/bin/env bash
# Installed by ./setup bootstrap. Blocks commits that contain secrets or
# scripts that fail the lint (each check is skipped if its tool is missing).
rc=0
if ! command -v gitleaks >/dev/null; then
  echo "pre-commit: gitleaks not found, skipping secret scan" >&2
else
  # Newer gitleaks uses `git --staged`; older versions use `protect --staged`.
  { gitleaks git --pre-commit --staged --redact 2>/dev/null \
    || gitleaks protect --staged --redact; } || rc=1
fi
# Only repos that ship scripts/lint.sh (not the overlay) get linted.
lint="$(git rev-parse --show-toplevel)/scripts/lint.sh"
if [ -x "$lint" ]; then
  if ! command -v shellcheck >/dev/null; then
    echo "pre-commit: shellcheck not found, skipping lint" >&2
  else
    "$lint" || rc=1
  fi
fi
exit "$rc"
HOOK
    chmod +x "$hook"
    info "wrote $hook"
  done < <(repo_roots)
}

# ensure_bashrc_loader: make ~/.bashrc source every ~/.bashrc.d/*.sh. The block
# between the markers is rewritten on each run, so edits to it are replaced.
ensure_bashrc_loader() {
  local rc="$HOME/.bashrc" begin="# >>> setup:bashrc.d >>>" end="# <<< setup:bashrc.d <<<"
  local block
  # shellcheck disable=SC2016 # literal $HOME/$f is intended: expanded when ~/.bashrc runs the block
  block="$begin"$'\n''for f in "$HOME"/.bashrc.d/*.sh; do [ -r "$f" ] && . "$f"; done'$'\n'"$end"
  if ((DRY_RUN)); then
    info "would ensure the bashrc.d loader block in $rc"
    return 0
  fi
  touch "$rc"
  # Drop any previous block, then append the current one.
  sed -i "\|$begin|,\|$end|d" "$rc"
  printf '%s\n' "$block" >>"$rc"
}

# ensure_login_profile: login shells (most terminal emulators on NixOS) read
# ~/.bash_profile, ~/.bash_login or ~/.profile instead of ~/.bashrc. If none of
# them exists, create ~/.bash_profile that loads ~/.bashrc. An existing one is
# left alone (Ubuntu's stock ~/.profile already sources ~/.bashrc).
ensure_login_profile() {
  local f
  for f in .bash_profile .bash_login .profile; do
    [[ -e $HOME/$f ]] && return 0
  done
  if ((DRY_RUN)); then
    info "would create ~/.bash_profile to load ~/.bashrc"
    return 0
  fi
  # shellcheck disable=SC2016 # literal $HOME is intended: expanded when the login shell runs it
  printf '%s\n' '# Login shells: load ~/.bashrc too. Created by ./setup bootstrap.' \
    '[ -r "$HOME/.bashrc" ] && . "$HOME/.bashrc"' >"$HOME/.bash_profile"
}

# install_overlay_extras: run the overlay's own extras, if it has any: install
# its Nix package set (overlay flake.nix, package set named after the profile)
# and run its scripts/*.sh (each accepts --dry-run). Skipped without an overlay.
install_overlay_extras() {
  [[ -n $OVERLAY_ROOT && $OVERLAY_ROOT != "$REPO_ROOT" ]] || return 0
  echo "[overlay] extras from $OVERLAY_ROOT"
  # NixOS gets packages from nixos-rebuild, so only other distros use a profile.
  if [[ $DISTRO != nixos && -f $OVERLAY_ROOT/flake.nix ]]; then
    if ! ((DRY_RUN)) && grep -q "setup-overlay-$PROFILE" < <(nix_cmd profile list 2>/dev/null); then
      nix_cmd profile upgrade --all
    else
      run nix --extra-experimental-features 'nix-command flakes' \
        profile install "$OVERLAY_ROOT#$PROFILE"
    fi
  fi
  local s
  for s in "$OVERLAY_ROOT"/scripts/*.sh; do
    [[ -x $s ]] || continue
    if ((DRY_RUN)); then run "$s" --dry-run; else run "$s"; fi
  done
}

# setup_agent_status: register agent-status with Claude Code and opencode
# (idempotent). Needs agent-status on PATH, i.e. after the Nix profile install.
setup_agent_status() {
  if ! command -v agent-status >/dev/null; then
    info "agent-status not on PATH; skipping its Claude Code/opencode setup"
    return 0
  fi
  run agent-status setup claudecode
  if command -v opencode >/dev/null; then
    run agent-status setup opencode
  fi
}

# link_dotfiles: install the bashrc loader, then hand over to link.sh
# (forwarding --dry-run).
link_dotfiles() {
  echo "[8/8] symlinks"
  ensure_bashrc_loader
  ensure_login_profile
  if ((DRY_RUN)); then
    "$REPO_ROOT/scripts/link.sh" --dry-run
  else
    "$REPO_ROOT/scripts/link.sh"
  fi
}

main() {
  while (($#)); do
    case "$1" in
      --profile) PROFILE="${2:?--profile needs personal|work}"; shift ;;
      --cli-only) CLI_ONLY=1 ;;
      --dry-run) DRY_RUN=1 ;;
      -h | --help) usage ;;
      *) usage 1 ;;
    esac
    shift
  done

  # An explicit --profile wins; otherwise use what local.env remembered.
  local requested="$PROFILE"
  load_local_env
  [[ -n $requested ]] && PROFILE="$requested"
  [[ $PROFILE == personal || $PROFILE == work ]] \
    || die "pass --profile personal|work (none remembered in $LOCAL_ENV)"

  DISTRO="$(detect_distro)"
  case "$DISTRO" in
    unknown) die "unsupported distro (need Ubuntu/Debian or Arch)" ;;
  esac
  if is_wsl; then
    CLI_ONLY=1
    info "WSL detected: GUI apps skipped"
  fi

  write_local_env
  # Re-read so the overlay path from local.env is in effect for later steps.
  load_local_env
  if [[ $DISTRO == nixos ]]; then
    info "NixOS: packages come from nixos-rebuild; skipping Nix, native and profile steps"
  else
    install_nix
    install_native
    install_nix_profile
  fi
  setup_git_identity
  setup_ssh_key
  install_hooks
  link_dotfiles
  setup_agent_status
  install_overlay_extras
  # tmux plugins that tmux.conf loads from ~/projects (every machine).
  sync_tmux_plugins clone
  # Wallpapers are for desktops only (CLI_ONLY is also set on WSL).
  ((CLI_ONLY)) || sync_wallpapers clone
  echo "done."
}

main "$@"
