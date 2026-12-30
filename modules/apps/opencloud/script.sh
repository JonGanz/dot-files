#!/bin/bash

SKIP_ON_WSL=true

# The AppImage is the upstream-supported Linux build; Flathub lags well behind.
OPENCLOUD_VERSION="5.0.0"
OPENCLOUD_BASE_URL="https://github.com/opencloud-eu/desktop/releases/download/v${OPENCLOUD_VERSION}"
OPENCLOUD_SHA256_X86_64="efc24a888e2364a50365da402ec68c8fb46f77b7db07b39c577d940d7a814df8"
OPENCLOUD_SHA256_ARM64="424f8a27126c86756d1b33a6dbcad9a56a42d6464125fc0e59ac14804845d308"
OPENCLOUD_DEST="$HOME/.local/bin/opencloud-desktop"

install() {
    local arch sha
    arch=$(get_arch uname) || return 1
    case "$arch" in
        x86_64) sha=$OPENCLOUD_SHA256_X86_64 ;;
        arm64) sha=$OPENCLOUD_SHA256_ARM64 ;;
        *) log_error "No OpenCloud build for $arch"; return 1 ;;
    esac

    if is_arch; then
        pkg_install fuse2 || return 1
    elif is_ubuntu; then
        pkg_install libfuse2t64 || return 1
    fi

    if [ -x "$OPENCLOUD_DEST" ] && echo "$sha  $OPENCLOUD_DEST" | sha256sum -c --status; then
        log_success "OpenCloud Desktop v$OPENCLOUD_VERSION is already installed."
        return 0
    fi

    local tmp_dir status=0
    tmp_dir=$(mktemp -d)
    if ! download_file "$OPENCLOUD_BASE_URL/OpenCloud_Desktop-v${OPENCLOUD_VERSION}-linux-gcc-${arch}.AppImage" "$tmp_dir/opencloud"; then
        status=1
    elif ! echo "$sha  $tmp_dir/opencloud" | sha256sum -c --status; then
        log_error "SHA256 mismatch for OpenCloud Desktop; refusing to install."
        status=1
    # `command` is required: a bare `install` would call this function.
    elif ! command install -D -m 755 "$tmp_dir/opencloud" "$OPENCLOUD_DEST"; then
        log_error "Failed to install OpenCloud Desktop to $OPENCLOUD_DEST"
        status=1
    else
        log_success "OpenCloud Desktop v$OPENCLOUD_VERSION installed to $OPENCLOUD_DEST"
    fi

    rm -rf "$tmp_dir"
    return "$status"
}

configure() {
    local icon="usr/share/icons/hicolor/256x256/apps/opencloud.png"
    local icon_dest="$HOME/.local/share/icons/hicolor/256x256/apps/opencloud.png"
    local desktop="$HOME/.local/share/applications/opencloud.desktop"

    local tmp_dir
    tmp_dir=$(mktemp -d)
    if ! (cd "$tmp_dir" && "$OPENCLOUD_DEST" --appimage-extract "$icon" >/dev/null) \
        || ! command install -D -m 644 "$tmp_dir/squashfs-root/$icon" "$icon_dest"; then
        log_warn "Could not extract the OpenCloud icon."
    fi
    rm -rf "$tmp_dir"

    mkdir -p "$(dirname "$desktop")"
    cat > "$desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=OpenCloud Desktop
GenericName=Folder Sync
Comment=OpenCloud desktop synchronization client
Exec=$OPENCLOUD_DEST --showsettings
Icon=opencloud
Terminal=false
Categories=Utility;
MimeType=application/vnd.opencloud;
StartupWMClass=opencloud
Actions=Quit;

[Desktop Action Quit]
Name=Quit OpenCloud Desktop
Exec=$OPENCLOUD_DEST --quit
DESKTOP
}

update() {
    install
}
