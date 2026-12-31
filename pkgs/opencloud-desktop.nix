# pkgs/opencloud-desktop.nix - OpenCloud desktop client, bumped ahead of
# nixpkgs (which still has 4.0.0) by overriding its derivation.
# Drop this file and use pkgs.opencloud-desktop again once nixpkgs catches up.
# To update: bump a `version`, set its `hash` to lib.fakeHash, copy Nix's "got:".
{
  opencloud-desktop,
  libre-graph-api-cpp-qt-client,
  fetchFromGitHub,
}:
let
  # 5.x needs LibreGraphAPI >= 1.0.8. nixpkgs has 1.0.4 from owncloud; newer
  # releases come from OpenCloud's fork of the same library.
  libreGraphApi = libre-graph-api-cpp-qt-client.overrideAttrs (finalAttrs: old: {
    version = "1.0.8";
    src = fetchFromGitHub {
      owner = "opencloud-eu";
      repo = "libre-graph-api-cpp-qt-client";
      tag = "v${finalAttrs.version}";
      hash = "sha256-Lskgu+fkHwv7U3Pd3BIefpDWml32gXtBzMhKy4v6+zg=";
    };
    # nixpkgs' postPatch bumps an old cmake_minimum_required that the fork
    # has already fixed, so it would fail here.
    postPatch = "";
  });
in
(opencloud-desktop.override { libre-graph-api-cpp-qt-client = libreGraphApi; }).overrideAttrs
  (finalAttrs: old: {
    version = "5.0.0";
    src = fetchFromGitHub {
      owner = "opencloud-eu";
      repo = "desktop";
      tag = "v${finalAttrs.version}";
      hash = "sha256-BQ+JOIH4FcwRBbaLRD8Ka4nCs0g5nlIB5LNJ/6TU06k=";
    };
  })
