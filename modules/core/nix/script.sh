#!/bin/bash

# Optional: Nix (no Home Manager) managing the CLI tools in nix/flake.nix.
# Runs alongside the other modules; to back out: remove the profile entry,
# the ~/.bashrc.d/zz-nix.sh link and /nix.

NIX_FLAKE="$DIR/nix"
NIX_DAEMON_SH="/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh"

nix_env() {
    # shellcheck disable=SC1090
    [ -r "$NIX_DAEMON_SH" ] && . "$NIX_DAEMON_SH"
    has_cmd nix
}

# Name of our entry in the Nix profile, empty if absent. Nix picks the name itself
# (from the flake's directory, plus a suffix on collision), so look it up by URL.
nix_profile_entry() {
    nix profile list | awk -v url="path:$NIX_FLAKE" '
        /^Name:/ { name = $2 }
        /^Original flake URL:/ && substr($0, index($0, "path:")) == url { print name; exit }'
}

install() {
    if nix_env; then
        return 0
    fi
    if is_arch; then
        pkg_install nix
        sudo systemctl enable --now nix-daemon.service
        sudo usermod -aG nix-users "$USER"
    else
        local installer
        installer="$(mktemp)"
        download_file https://nixos.org/nix/install "$installer" || return 1
        sh "$installer" --daemon --yes || return 1
        rm -f "$installer"
    fi
    nix_env
}

configure() {
    mkdir -p "$HOME/.config/nix"
    symlink_file "$DIR/config/nix/nix.conf" "$HOME/.config/nix/nix.conf"
    bashrc_d_link "$DIR/config/nix/bashrc.sh" zz-nix

    nix_env || { log_error "nix not on PATH (start a new shell after the first install)"; return 1; }

    local entry
    entry="$(nix_profile_entry)"
    if [ -n "$entry" ]; then
        nix profile upgrade "$entry" || return 1
    else
        nix profile install "path:$NIX_FLAKE#default" || return 1
    fi
}

update() {
    # Refresh the pinned nixpkgs; configure() then rebuilds the profile from it.
    nix_env || return 1
    nix flake update --flake "path:$NIX_FLAKE"
}
