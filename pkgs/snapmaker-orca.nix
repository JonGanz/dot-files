# pkgs/snapmaker-orca.nix - Snapmaker Orca, built from Snapmaker's source by
# overriding nixpkgs' `orca-slicer` derivation (no fork, no flatpak).
# Used from packages.nix (desktopPersonal), so NixOS desktops only; on
# Kubuntu/Arch see the note in native/flatpak.personal.txt and the README.
#
# STATUS: UNTESTED (Nix was not available when this was written). Reviewed
# against nixpkgs' orca-slicer (2.5.x) and Snapmaker v2.4.2's CMake files.
# Snapmaker's tree is closer to upstream OrcaSlicer 2.3.x (deps: Boost 1.84,
# CGAL 5.4, OCCT 7.6, wxWidgets 3.1 fork, GLEW), so this overrides the
# 2.5.x derivation back to those dependency versions. Expect further
# iteration on `postPatch`, `cmakeFlags`, `buildInputs` from the build log.
# Fallback base if this proves too hard: nixpkgs commit e749b91730 (orca-slicer
# 2.3.2: wxwidgets_3_1, cgal_5, occt_7_6, glew) -> pin it via fetchTarball and
# overrideAttrs src/version/postPatch from there instead.
#
# Hashes: both `hash` values below were computed WITHOUT Nix (tarball ->
# NAR sha256 in Python; the hasher reproduced nixpkgs' known hash for
# JacobStoren/SolveSpaceLib). They are unverified; if Nix reports a hash
# mismatch, copy its "got:" value in. To update, bump `version` (tag is
# "v<version>") and `profilesRev` (the submodules/Profiles gitlink at that
# tag), set the hashes to lib.fakeHash, and copy the "got:" values.
{
  lib,
  orca-slicer,
  fetchFromGitHub,
  makeFontsConf,
  dejavu_fonts,
  liberation_ttf,
  # Snapmaker's tree wants the older dependency generation (see header).
  cgal_5,
  opencascade-occt_7_6,
  glew,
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

  # Snapmaker's CMake runs `git submodule update` for submodules/Profiles at
  # configure time, which cannot work in the sandbox (GitHub tarballs have no
  # submodules and no .git). So the profiles repo is fetched separately and
  # copied into place in postPatch, and the git calls are stripped.
  # `profilesRev` is the gitlink recorded for submodules/Profiles at the tag
  # (GitHub API: contents/submodules?ref=v<version>).
  profilesRev = "655b5b7f1711d1aa64d5fd00e061ba76514b0e4c";
  profiles = fetchFromGitHub {
    owner = "Snapmaker";
    repo = "snapmaker-profiles";
    rev = profilesRev;
    # Computed without Nix (unverified; on mismatch use Nix's "got:" value).
    hash = "sha256-g4tmy6cyfZ+Mn2Wz34iy/eVXYb+79ZZmfeGO03SzhOg=";
  };
in
# Always build with the NVIDIA workaround args that nixpkgs already knows
# about (Mesa zink: the 3D view is blank / crashes on NVIDIA's proprietary GL).
# It is harmless on other GPUs but swaps in software-ish GL on AMD/Intel; if
# this machine is not NVIDIA, change to `false`.
# cgal / occt: nixpkgs targets CGAL 6 + OCCT 8; Snapmaker's deps pin CGAL 5.4
# and OCCT 7.6 (deps/CGAL, deps/OCCT), so swap them via the function args.
# UNCERTAIN: wxWidgets stays at nixpkgs' 3.3 (upstream Orca 2.3.x used
# wxwidgets_3_1); Snapmaker's fork may need API fixes, in which case a 3.1
# override is hard because wxinspector/the wx overrides are tied to 3.3.
(orca-slicer.override {
  withNvidiaGLWorkaround = true;
  cgal = cgal_5;
  opencascade-occt_8 = opencascade-occt_7_6;
}).overrideAttrs
  (finalAttrs: old: {
    pname = "snapmaker-orca";
    version = "2.4.2";

    src = fetchFromGitHub {
      owner = "Snapmaker";
      repo = "OrcaSlicer";
      tag = "v${finalAttrs.version}";
      # Computed WITHOUT Nix (tarball -> NAR sha256 in Python), unverified.
      # If Nix reports a mismatch, paste the "got:" hash here. No
      # fetchSubmodules: the one submodule (Profiles) is fetched above.
      hash = "sha256-GktF0XvNmwbfpnqchmOaexQ0EOWemm4cVDzC8v2Ga3Y=";
    };

    # Snapmaker's GUI needs GLEW (nixpkgs' 2.5.x derivation dropped it).
    # The inherited list also pulls python/uv/libdatachannel/assimp/slvs
    # (2.5-only, unused here, just extra build cost); slvs is removed because
    # its derivation copies deps/SLVS from src, which Snapmaker lacks.
    buildInputs =
      (lib.filter (d: !(d ? pname && d.pname == "orca-slicer-slvs")) old.buildInputs) ++ [ glew ];

    # Only the ilmbase-removal patch (needed for nixpkgs' OpenVDB) is kept; it
    # was dry-run applied to this tree. The other nixpkgs patches either
    # failed here (opencv-world, update-check) or are redundant
    # (webkit link: Snapmaker's slic3r/CMakeLists already links webkit2gtk).
    patches = [ ./patches/no-ilmbase.patch ];

    # Replaces nixpkgs' postPatch (which --replace-fail's 2.5-only lines).
    postPatch = ''
      # nixpkgs' libnoise installs headers under include/noise
      sed -i 's|"libnoise/noise.h"|"noise/noise.h"|' src/libslic3r/Feature/FuzzySkin/FuzzySkin.cpp
      # nixpkgs' nlopt has a single libnlopt (no separate nlopt_cxx)
      sed -i 's|nlopt_cxx|nlopt|g' cmake/modules/FindNLopt.cmake
      # Link opencv_core/imgproc instead of opencv_world (nixpkgs has none)
      sed -i 's|opencv_world|opencv_core opencv_imgproc|' src/libslic3r/CMakeLists.txt
      # CMakeLists forces OpenCASCADE_DIR to "''${CMAKE_PREFIX_PATH}/lib/cmake/occt"
      # (their deps prefix); drop it so find_package uses nix's prefix path.
      sed -i '/^set(OpenCASCADE_DIR /d' CMakeLists.txt
      # Profiles "submodule": copy in, and strip the git calls (see `profiles`).
      mkdir -p submodules/Profiles
      cp -r ${profiles}/. submodules/Profiles/
      chmod -R u+w submodules/Profiles
      sed -i -e '/^profiles_git(/d' -e '/^find_package(Git REQUIRED)/d' \
        cmake/SyncSnapmakerProfiles.cmake
    '';

    # cmakeFlags are inherited from nixpkgs. 2.5-only options (python/uv, ...)
    # are ignored by cmake (-Wno-dev); wx-config/expat/libnoise flags still
    # apply. Not set: SLIC3R_STATIC (false inherited), sentry (off on Linux).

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

    # nixpkgs' postInstall removes include/lib and links uv paths that do not
    # exist in Snapmaker's tree; keep only the safe part.
    postInstall = ''
      rm -f $out/LICENSE.txt
    '';

    meta = old.meta // {
      description = "Snapmaker Orca slicer (Snapmaker's OrcaSlicer fork), built from source";
      homepage = "https://github.com/Snapmaker/OrcaSlicer";
      changelog = "https://github.com/Snapmaker/OrcaSlicer/releases/tag/v${finalAttrs.version}";
      # Snapmaker's CMake names the binary snapmaker-orca (resources in
      # share/Snapmaker_Orca), not orca-slicer.
      mainProgram = "snapmaker-orca";
    };
  })
