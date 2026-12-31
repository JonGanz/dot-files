# pkgs/snapmaker-orca.nix - Snapmaker Orca, built from Snapmaker's source by
# overriding nixpkgs' `orca-slicer` derivation (no fork, no flatpak).
# Used from packages.nix (desktopPersonal), so NixOS desktops only; on
# Kubuntu/Arch see the note in native/flatpak.personal.txt and the README.
#
# STATUS: builds against the flake's nixpkgs (orca-slicer 2.4.2 there, which
# already uses CGAL 5, OCCT 7.6 and GLEW like Snapmaker's tree). The main
# deviation is wxWidgets: Snapmaker's GUI needs 3.1, nixpkgs uses 3.3 (see
# `wx31` below). If a nixpkgs bump breaks the build, compare its orca-slicer
# package.nix against the overrides here first.
#
# Hashes: verified by Nix. To update, bump `version` (tag is "v<version>")
# and `profilesRev` (the submodules/Profiles gitlink at that tag), set both
# hashes to lib.fakeHash, and copy in the "got:" values Nix reports.
{
  lib,
  orca-slicer,
  fetchFromGitHub,
  makeFontsConf,
  dejavu_fonts,
  liberation_ttf,
  libnoise,
  wxwidgets_3_1,
  stdenv,
  fetchurl,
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
    hash = "sha256-g4tmy6cyfZ+Mn2Wz34iy/eVXYb+79ZZmfeGO03SzhOg=";
  };

  # Snapmaker's GUI code targets wxWidgets 3.1 (their deps build SoftFever's
  # 3.1 fork); against nixpkgs' 3.3 it fails with ~30 API errors (wxTimerEvent,
  # wxList::Node, implicit wxString conversions). Same options nixpkgs uses.
  wx31 =
    (wxwidgets_3_1.override {
      withPrivateFonts = true;
      withWebKit = true;
      withEGL = true;
      withCurl = true; # wxWebRequest (used by the device/release-note panels)
    }).overrideAttrs
      (old: {
        # wxDEBUG_LEVEL=0, as Snapmaker's deps build it (wxBUILD_DEBUG_LEVEL=0)
        # and nixpkgs' orca-slicer does for 3.3: otherwise wxASSERTs in the
        # app (e.g. StateColor.cpp's colour lookup) pop up "An assertion
        # failed!" dialogs at startup.
        configureFlags = old.configureFlags ++ [ "--disable-debug_flag" ];
      });
  # Replace nixpkgs' wxWidgets 3.3 in an input list with wx31.
  swapWx = map (d: if d ? pname && d.pname == "wxwidgets" then wx31 else d);

  # Snapmaker Connect: the prebuilt helper (snapmaker_control) plus the Flutter
  # web UI behind the Home/Device tabs. Orca talks to the U1 only through it;
  # without it those tabs just show the "how to connect" video. Official builds
  # download it at packaging time (scripts/packaging/stage_connect_bundle.py),
  # which a source build skips. Version and sha256 come from the source's
  # .github/connect-bundle.lock.json: update both together with `version`.
  connect = stdenv.mkDerivation (finalAttrs: {
    pname = "snapmaker-connect";
    version = "1.10.5";
    src = fetchurl {
      url = "https://github.com/Snapmaker/snapmaker_control/releases/download/v${finalAttrs.version}/snapmaker_control-${finalAttrs.version}-linux-x64.tar.gz";
      sha256 = "1e2c4c3edd38eb9afa295b0fded0550e1cb9880378a844a5f4e1a6e744504777";
    };
    sourceRoot = ".";
    # A compiled Dart program: its app code is appended to the ELF, and
    # patchelf/autoPatchelfHook corrupts that (it then only prints the Dart VM
    # usage). So it is installed untouched; it needs only glibc plus the
    # standard /lib64/ld-linux-x86-64.so.2, which programs.nix-ld provides
    # (enabled with Orca in nixos/default.nix).
    dontPatchELF = true;
    dontStrip = true;
    installPhase = ''
      install -Dm755 snapmaker_control_linux_x64 $out/snapmaker_control_linux_x64
      cp -r web $out/web
    '';
    meta.platforms = [ "x86_64-linux" ];
  });
in
# Always build with the NVIDIA workaround args that nixpkgs already knows
# about (Mesa zink: the 3D view is blank / crashes on NVIDIA's proprietary GL).
# It is harmless on other GPUs but swaps in software-ish GL on AMD/Intel; if
# this machine is not NVIDIA, change to `false`.
(orca-slicer.override { withNvidiaGLWorkaround = true; }).overrideAttrs
  (finalAttrs: old: {
    pname = "snapmaker-orca";
    version = "2.4.2";

    src = fetchFromGitHub {
      owner = "Snapmaker";
      repo = "OrcaSlicer";
      tag = "v${finalAttrs.version}";
      # No fetchSubmodules: the one submodule (Profiles) is fetched above.
      hash = "sha256-GktF0XvNmwbfpnqchmOaexQ0EOWemm4cVDzC8v2Ga3Y=";
    };

    nativeBuildInputs = swapWx old.nativeBuildInputs;
    buildInputs = swapWx old.buildInputs;

    # Only the ilmbase-removal patch (needed for nixpkgs' OpenVDB) is kept; it
    # was dry-run applied to this tree. The other nixpkgs patches either
    # failed here (opencv-world, update-check) or are replaced by a postPatch
    # edit (webkit link).
    patches = [ ./patches/no-ilmbase.patch ];

    # nixpkgs' prePatch seds files that differ in Snapmaker's tree; the
    # equivalent edits are in postPatch below.
    prePatch = "";

    # Replaces nixpkgs' postPatch (its --replace-fail edits don't match here).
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
      # Snapmaker links webkit2gtk only when FLATPAK is set, but WebView.cpp
      # calls it directly (nixpkgs' orca-slicer patches the same link in).
      echo 'target_link_libraries(libslic3r_gui -lwebkit2gtk-4.1)' >> src/slic3r/CMakeLists.txt
      # Profiles "submodule": copy in, and strip the git calls (see `profiles`).
      mkdir -p submodules/Profiles
      cp -r ${profiles}/. submodules/Profiles/
      chmod -R u+w submodules/Profiles
      sed -i -e '/^profiles_git(/d' -e '/^find_package(Git REQUIRED)/d' \
        cmake/SyncSnapmakerProfiles.cmake
    '';

    # cmakeFlags are inherited from nixpkgs. Snapmaker's Findlibnoise.cmake
    # reads LIBNOISE_LIBRARY (nixpkgs sets upstream's LIBNOISE_LIBRARY_RELEASE).
    # Not set: SLIC3R_STATIC (false inherited), sentry (off on Linux).
    cmakeFlags = old.cmakeFlags ++ [
      (lib.cmakeFeature "LIBNOISE_LIBRARY" "${libnoise}/lib/libnoise-static.a")
    ];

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
    # Then stage Snapmaker Connect into the resources dir the way their
    # packaging script does: the CLI next to the resources, and its
    # flutter_web replacing the copy in the source tree.
    postInstall = ''
      rm -f $out/LICENSE.txt
      res=$out/share/Snapmaker_Orca
      # A symlink, not a copy: this derivation's fixup (strip, patchelf,
      # separateDebugInfo) would corrupt a copied Dart binary; it skips links.
      ln -s ${connect}/snapmaker_control_linux_x64 $res/snapmaker_control_linux_x64
      rm -rf $res/web/flutter_web
      cp -r ${connect}/web/flutter_web $res/web/flutter_web
      chmod -R u+w $res/web/flutter_web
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
