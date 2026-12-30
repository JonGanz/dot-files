{
  # CLI tools managed by Nix, in parallel with the setup.sh modules.
  # Terminal-only on purpose: GUI apps stay on pacman/apt/flatpak (no GL on non-NixOS).
  # Apply with:  nix profile install path:$PWD#default   (core/nix does this)
  description = "setup: Nix-managed CLI tools";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAll = f: nixpkgs.lib.genAttrs systems (s: f nixpkgs.legacyPackages.${s});
      tools = pkgs: with pkgs; [
        # core/essentials
        bats curl dos2unix fzf jq ripgrep shellcheck tree unzip
        # core/*
        git tmux neovim lazygit lazydocker oh-my-posh
        # apps/*
        glow yazi zellij taskwarrior3 lazysql
      ];
    in {
      packages = forAll (pkgs: {
        default = pkgs.buildEnv {
          name = "setup-cli";
          paths = tools pkgs;
        };
      });

      devShells = forAll (pkgs: {
        default = pkgs.mkShell { packages = [ pkgs.shellcheck pkgs.bats ]; };
      });
    };
}
