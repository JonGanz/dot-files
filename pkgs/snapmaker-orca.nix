# pkgs/snapmaker-orca.nix - Snapmaker Orca, built from Snapmaker's source by
# overriding nixpkgs' `orca-slicer` derivation (no fork, no flatpak).
# Used from packages.nix (desktopPersonal), so NixOS desktops only; on
# Kubuntu/Arch see the note in native/flatpak.personal.txt and the README.
#
# STATUS: UNTESTED. Snapmaker's fork (v2.4.x) is based on an older OrcaSlicer
# than nixpkgs' orca-slicer (2.5.x), so the build likely needs fixing up on
# first try. Expect to iterate on `patches`, `postPatch`, `cmakeFlags` and
# `buildInputs` below using the build log.
#
# To update / fill in the hash:
#   1. Set `version` to the latest tag at
#      https://github.com/Snapmaker/OrcaSlicer/releases (tag is "v<version>").
#   2. nix-shell -p nix-prefetch-github --run \
#        'nix-prefetch-github Snapmaker OrcaSlicer --rev v2.4.2'
#      and paste the "hash" value below (or set hash = lib.fakeHash and copy
#      the "got:" hash from the first failed build).
{
  lib,
  pkgs,
  orca-slicer,
  fetchFromGitHub,
  makeFontsConf,
  dejavu_fonts,
  liberation_ttf,
}:
let
  # Fonts Orca may see. The host's legacy Type1/bitmap fonts and the colour
  # emoji / CJK .ttc collections crashed libpangoft2 in the old flatpak
  # install, so expose only plain scalable fonts instead of the system set.
  # Add more font packages here if the UI needs them.
  fontsConf = makeFontsConf {
    fontDirectories = [
      dejavu_fonts
      liberation_ttf
    ];
  };
in
# Always build with the NVIDIA workaround args that nixpkgs already knows
# about (Mesa zink: the 3D view is blank / crashes on NVIDIA's proprietary GL).
# It is harmless on other GPUs but swaps in software-ish GL on AMD/Intel; if
# this machine is not NVIDIA, change to `false`.
(orca-slicer.override { withNvidiaGLWorkaround = true; }).overrideAttrs (old: rec {
  pname = "snapmaker-orca";
  version = "2.4.2";

  src = fetchFromGitHub {
    owner = "Snapmaker";
    repo = "OrcaSlicer";
    tag = "v${version}";
    # PLACEHOLDER: replace (see header). Build fails with the real hash in "got:".
    hash = lib.fakeHash;
  };

  # nixpkgs' patches target OrcaSlicer 2.5.x and will not apply to Snapmaker's
  # tree. Start with none; re-add (as files under pkgs/patches/, carried
  # in-repo) only what the build log shows is needed, e.g. no-ilmbase,
  # dont-link-opencv-world, wxWidgets API fixes.
  patches = [ ];

  # nixpkgs' postPatch substitutes 2.5-only lines with --replace-fail, which
  # would abort here; drop it. Re-add fixups (libnoise header paths, bundled
  # python/ffmpeg paths) only if Snapmaker's tree has the same lines.
  postPatch = "";

  # Flags for options that exist only in 2.5 are ignored by cmake (-Wno-dev),
  # so the inherited list is kept as is.

  # Extra wrapper env on top of nixpkgs' (which already sets the NVIDIA/zink
  # variables via withNvidiaGLWorkaround):
  #  - FONTCONFIG_FILE: only the scalable fonts above (pango crash fix).
  #  - GTK_USE_PORTAL=1: native portal file dialogs, as the flatpak had.
  # KNOWN ISSUE carried over: the old flatpak still segfaulted in libpangoft2
  # when a file dialog listed a directory with CJK filenames; unknown whether
  # the native build is affected.
  preFixup = (old.preFixup or "") + ''
    gappsWrapperArgs+=(
      --set FONTCONFIG_FILE ${fontsConf}
      --set GTK_USE_PORTAL 1
    )
  '';

  # nixpkgs' postInstall removes files / links uv paths that may not exist in
  # Snapmaker's tree; keep only the safe part.
  postInstall = ''
    rm -f $out/LICENSE.txt
  '';

  meta = old.meta // {
    description = "Snapmaker Orca slicer (Snapmaker's OrcaSlicer fork), built from source";
    homepage = "https://github.com/Snapmaker/OrcaSlicer";
    mainProgram = old.meta.mainProgram or "orca-slicer";
  };
})
