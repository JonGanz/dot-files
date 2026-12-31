# packages.nix - every package list lives here, as a function of `pkgs`.
#
# Used by flake.nix (an installable bundle for Ubuntu/Arch/WSL) and by
# nixos/default.nix (system packages on NixOS), so adding a tool here adds it
# everywhere. Other distros install GUI apps from native/ instead (Nix GUI apps
# misbehave off NixOS), which is why the `desktop*` lists are NixOS-only.
pkgs:
rec {
  # Tools every machine gets.
  base = with pkgs; [
    # essentials
    bats
    curl
    wget
    dos2unix
    ffmpeg
    fzf
    imagemagick
    jq
    ripgrep
    fd
    resvg
    shellcheck
    gitleaks
    tree
    unzip
    # core
    git
    tmux
    neovim
    # build tools neovim plugins (treesitter) need to compile parsers
    gcc
    gnumake
    tree-sitter
    lazygit
    lazydocker
    oh-my-posh
    # apps
    glow
    yazi
    claude-code
    agent-status # from the agent-status flake input, via overlay in flake.nix
    opencode
    # sdks (node is pinned to the 24 line)
    nodejs_24
    rustup
    go
    omnisharp-roslyn  # C# LSP; Mason's registry entry is broken
    python3
    python3Packages.pip
  ];

  # Extra tools per profile. Add to these lists as needs diverge.
  personal = [ ];
  work = with pkgs; [
    ansible
    rsync
    lazysql
    taskwarrior3
    timewarrior
    github-copilot-cli
  ];

  # Maintained but not part of any profile. Install with:
  #   nix profile install .#optional
  optional = with pkgs; [
    zellij
    zig_0_15
    syncthing
  ];

  # GUI apps, installed system-wide on NixOS only.
  desktop = with pkgs; [
    wezterm
    gimp
    inkscape
    spotify
    blender
    brave
    signal-desktop
    bitwarden-desktop
    mpv
    zapzap # WhatsApp (unofficial wrapper)
    # Wayland clipboard CLI (wl-copy/wl-paste). Hex needs it on PATH: its
    # autostart entry runs the unwrapped binary, skipping the PATH its wrapper adds.
    wl-clipboard
    # Hex (voice dictation) is added in nixos/default.nix from its flake input.
  ];
  # steam is enabled in nixos/default.nix instead. Snapmaker Orca is built from
  # source by pkgs/snapmaker-orca.nix.
  desktopPersonal = [ (pkgs.callPackage ./pkgs/snapmaker-orca.nix { }) ] ++ (with pkgs; [
    discord
    localsend
    jellyfin-desktop # successor of jellyfin-media-player
    readest
    openscad
    (callPackage ./pkgs/opencloud-desktop.nix { }) # OpenCloud sync client, 5.x (nixpkgs lags)
  ]);
  desktopWork = with pkgs; [ mysql-workbench drawio ];

  # forProfile / desktopForProfile: pick the lists for "personal" or "work".
  forProfile = profile: base ++ (if profile == "work" then work else personal);
  desktopForProfile = profile:
    desktop ++ (if profile == "work" then desktopWork else desktopPersonal);
}
