#!/bin/bash

ORCA_VERSION="2.4.2"
ORCA_URL="https://github.com/Snapmaker/OrcaSlicer/releases/download/v${ORCA_VERSION}/Snapmaker_Orca-Linux-flatpak_V${ORCA_VERSION}_x86_64.flatpak"
ORCA_SHA256="295e05ff9b25e97e325d58b2eb47a76e97710897f0ce9a79cb9167dad823f44e"
ORCA_MARKER="$HOME/.local/state/snapmaker-orca/installed.sha256"

install() {
    if is_wsl; then
        log_warn "Skipping Snapmaker Orca (GUI) in WSL environment."
        return
    fi

    if ! has_cmd flatpak; then
        pkg_install flatpak
    fi

    if [ -f "$ORCA_MARKER" ] && [ "$(cat "$ORCA_MARKER")" = "$ORCA_SHA256" ]; then
        log_success "Snapmaker Orca v$ORCA_VERSION is already installed."
        return
    fi

    local tmp_dir bundle
    tmp_dir=$(mktemp -d)
    bundle="$tmp_dir/snapmaker-orca.flatpak"

    log_info "Downloading Snapmaker Orca v$ORCA_VERSION..."
    if ! curl -fSL "$ORCA_URL" -o "$bundle"; then
        log_error "Failed to download Snapmaker Orca from $ORCA_URL"
        rm -rf "$tmp_dir"
        return 1
    fi

    if ! echo "$ORCA_SHA256  $bundle" | sha256sum -c --status; then
        log_error "SHA256 mismatch for Snapmaker Orca bundle; refusing to install."
        rm -rf "$tmp_dir"
        return 1
    fi

    log_info "Installing Snapmaker Orca v$ORCA_VERSION via flatpak..."
    if flatpak install --user -y --or-update "$bundle"; then
        mkdir -p "$(dirname "$ORCA_MARKER")"
        echo "$ORCA_SHA256" > "$ORCA_MARKER"
        log_success "Snapmaker Orca v$ORCA_VERSION installed."
    else
        log_error "flatpak failed to install Snapmaker Orca."
    fi

    rm -rf "$tmp_dir"
}

configure() {
    is_wsl && return 0

    # Host NVIDIA driver needs the matching Flatpak GL runtime, else Orca falls
    # back to software GL and segfaults.
    local nv
    nv=$(sed -n 's/.*Module  *\([0-9][0-9.]*\) .*/\1/p' /proc/driver/nvidia/version 2>/dev/null | head -1)
    if [ -n "$nv" ]; then
        flatpak install --system -y flathub "org.freedesktop.Platform.GL.nvidia-${nv//./-}//1.4" \
            || log_warn "Could not install Flatpak NVIDIA GL runtime for driver $nv"
    fi

    # Orca's 3D view doesn't render on NVIDIA's proprietary GL; Mesa zink
    # (GL over the NVIDIA Vulkan driver) renders correctly at GPU speed.
    # Hide legacy Type1/X11 host fonts that crash libpangoft2.
    local conf="$HOME/.config/snapmaker-orca/fonts.conf"
    symlink_file "$DIR/config/snapmaker-orca/fonts.conf" "$conf" || return 1
    # KNOWN ISSUE: Orca still segfaults in libpangoft2 when a file dialog lists
    # a directory containing CJK filenames. It does not crash under
    # `flatpak run --devel` (which relaxes the seccomp filter), so adding
    # `--allow=devel` below is a working but sandbox-weakening workaround. It is
    # deliberately not applied; the real cause (likely a seccomp-blocked
    # syscall) is unidentified. Avoid CJK filenames, or compare `strace -f`.
    flatpak override --user \
        --filesystem="$HOME/.config/snapmaker-orca:ro" \
        --env=FONTCONFIG_FILE="$conf" \
        --env=GTK_USE_PORTAL=1 \
        --env=__GLX_VENDOR_LIBRARY_NAME=mesa \
        --env=MESA_LOADER_DRIVER_OVERRIDE=zink \
        --env=__EGL_VENDOR_LIBRARY_FILENAMES=/usr/lib/x86_64-linux-gnu/GL/default/share/glvnd/egl_vendor.d/50_mesa.json \
        io.github.Snapmaker.Snapmaker_Orca
}

update() {
    install
}
