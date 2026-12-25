# nixos/default.nix - the NixOS module shared by every host in machines/.
#
# It adds this repo's package lists and desktop/dev defaults on top of whatever
# the host's own configuration.nix (usually the installer's) already says.
# Host-specific choices go in machines/<host>/default.nix via `setup.*` below.
{ config, lib, pkgs, inputs, ... }:

let
  cfg = config.setup;
  packages = import ../packages.nix pkgs;
in
{
  # --- Options a host can set -----------------------------------------------
  options.setup = {
    profile = lib.mkOption {
      type = lib.types.enum [ "personal" "work" ];
      description = "Which package profile (see packages.nix) this machine gets.";
    };
    desktop = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "KDE Plasma (replacing GNOME), desktop apps and fonts. Turn off for headless hosts.";
    };
    nvidia = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Proprietary NVIDIA driver (open kernel modules, Turing and newer) with 32-bit GL for Steam.";
    };
  };

  config = lib.mkMerge [
    # --- Always on ----------------------------------------------------------
    {
      # Flakes and the `nix` command, which this whole repo relies on.
      nix.settings.experimental-features = [ "nix-command" "flakes" ];

      # claude-code and a few others are unfree.
      nixpkgs.config.allowUnfree = true;

      # The CLI tools for this profile, available to every user.
      environment.systemPackages = packages.forProfile cfg.profile;

      # Delete unreferenced store paths (old generations, replaced GNOME) weekly.
      nix.gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 14d";
      };

      # Rootless docker, as in the old setup. DOCKER_HOST is set for you.
      virtualisation.docker.rootless = {
        enable = true;
        setSocketVariable = true;
      };
    }

    # --- KDE replaces whatever the installer set up -------------------------
    # Only one display manager may be enabled, so the installer's GNOME/GDM
    # (set in the host's configuration.nix) is overridden with mkForce. GNOME
    # leaves the system on the next rebuild; garbage collection frees its files.
    (lib.mkIf cfg.desktop {
      services.desktopManager.plasma6.enable = true;
      services.displayManager.sddm.enable = true;
      services.desktopManager.gnome.enable = lib.mkForce false;
      services.displayManager.gdm.enable = lib.mkForce false;
    })

    # --- NVIDIA (opt-in per host, e.g. RTX 3070) ----------------------------
    # Option names checked against nixpkgs nixos/modules/hardware/video/nvidia.nix
    # (not evaluated: Nix was unavailable when written). allowUnfree is set above.
    (lib.mkIf cfg.nvidia {
      # Loads the driver; also the trigger for the rest of the nvidia module.
      # Applies to Wayland sessions too, despite the name.
      services.xserver.videoDrivers = [ "nvidia" ];

      # OpenGL/Vulkan, plus 32-bit libraries for Steam and Proton.
      hardware.graphics = {
        enable = true;
        enable32Bit = true;
      };

      # Needed for Wayland (Plasma 6) and smooth X11; defaults on for >= 535.
      hardware.nvidia.modesetting.enable = true;

      # Open kernel modules: supported and recommended on Turing and newer (the
      # 3070 is Ampere). Must be set explicitly on driver >= 560. Use false for
      # Pascal or older cards.
      hardware.nvidia.open = true;

      # The nvidia-settings GUI.
      hardware.nvidia.nvidiaSettings = true;

      # Latest stable driver for the running kernel.
      hardware.nvidia.package = config.boot.kernelPackages.nvidiaPackages.stable;
    })

    # --- Desktop ------------------------------------------------------------
    (lib.mkIf cfg.desktop {
      environment.systemPackages = packages.desktopForProfile cfg.profile
        # Hex (voice dictation) comes from its own flake input.
        ++ [ inputs.hex.packages.${pkgs.stdenv.hostPlatform.system}.default ];

      fonts.packages = [ pkgs.nerd-fonts.jetbrains-mono ];

      programs.steam.enable = cfg.profile == "personal";

      # Tailscale daemon + CLI; run `sudo tailscale up` once to log in.
      services.tailscale.enable = true;
    })
  ];
}
