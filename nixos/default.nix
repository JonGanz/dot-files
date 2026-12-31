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
    models = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Mount a dedicated partition for large LLM model files.";
      };
      device = lib.mkOption {
        type = lib.types.str;
        example = "/dev/disk/by-label/models";
        description = "Block device of the models partition (prefer by-label or by-uuid paths).";
      };
      mountPoint = lib.mkOption {
        type = lib.types.str;
        default = "/models";
        description = "Where the models partition is mounted.";
      };
      fsType = lib.mkOption {
        type = lib.types.str;
        default = "ext4";
        description = "Filesystem type of the models partition.";
      };
      owner = lib.mkOption {
        type = lib.types.str;
        default = "root";
        description = "User that owns the mount point directory (set to your login user). There is no global setup user option, so this is per-feature.";
      };
    };

    ollama.enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Run Ollama as a pinned Docker container (127.0.0.1:11434), declared in this config. Uses the models partition for storage if setup.models.enable, and the GPU if setup.nvidia.";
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

      # Trim Plasma's default apps. Plasma turns on the whole KDE PIM suite
      # (Akonadi, KMail, import wizard, Akonadi console, Kontact, Merkuro,
      # KTNEF); none of it is used, so switch it off at the root.
      programs.kde-pim.enable = false;
      environment.plasma6.excludePackages = with pkgs.kdePackages; [
        kate # also removes KWrite
        khelpcenter
        discover # apps come from Nix on NixOS, not Discover/flatpak
      ];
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

    # --- NVIDIA container toolkit (CDI) ---------------------------------------
    # Generates a CDI spec (nvidia.com/gpu=all) at boot and turns on Docker's CDI
    # feature, so containers can use the GPU via `--device=nvidia.com/gpu=all`.
    # Option name checked against nixpkgs nixos/modules/services/hardware/
    # nvidia-container-toolkit (not evaluated: Nix was unavailable when written).
    (lib.mkIf cfg.nvidia {
      hardware.nvidia-container-toolkit.enable = true;
    })

    # --- Models partition (opt-in per host) -----------------------------------
    # nofail: a missing/unplugged disk must not drop boot into emergency mode.
    (lib.mkIf cfg.models.enable {
      fileSystems.${cfg.models.mountPoint} = {
        device = cfg.models.device;
        fsType = cfg.models.fsType;
        options = [ "nofail" ];
      };

      # Make the mounted root directory owned by the chosen user. tmpfiles
      # applies to the mounted filesystem's root once it is mounted.
      systemd.tmpfiles.rules = [
        "d ${cfg.models.mountPoint} 0755 ${cfg.models.owner} users -"
      ];
    })

    # --- Ollama (opt-in per host), pinned and versioned here -----------------
    # Runs via oci-containers on the *rootful* system docker daemon (systemd
    # units need it); the rootless daemon above is per-user and unrelated. The two
    # coexist: separate sockets and data dirs; DOCKER_HOST (set for login shells)
    # points your `docker` CLI at the rootless one, so `docker ps` will NOT show
    # this container: use `sudo DOCKER_HOST=unix:///run/docker.sock docker ps`.
    # Not evaluated: Nix was unavailable when written.
    (lib.mkIf cfg.ollama.enable {
      # oci-containers with the docker backend already enables this; explicit for clarity.
      virtualisation.docker.enable = true;
      virtualisation.oci-containers.backend = "docker";

      virtualisation.oci-containers.containers.ollama = {
        # Tag pinned together with its manifest digest (tag for humans, digest
        # for reproducibility). Bump both when upgrading.
        image = "ollama/ollama:0.40.26@sha256:668c3d617fb5909328accbb74eb435e2fde5573a6b8227636c6d90fa0abf52b5";
        autoStart = true;
        # Loopback only: not exposed to the network.
        ports = [ "127.0.0.1:11434:11434" ];
        volumes = [
          "${if cfg.models.enable then "${cfg.models.mountPoint}/ollama" else "/var/lib/ollama"}:/root/.ollama"
        ];
        # GPU through CDI (needs setup.nvidia, see the toolkit block above).
        extraOptions = lib.optional cfg.nvidia "--device=nvidia.com/gpu=all";
      };

      # Docker would create a missing bind-mount source as root anyway; make it
      # explicit so it exists with the right owner before the container starts.
      systemd.tmpfiles.rules = [
        "d ${if cfg.models.enable then "${cfg.models.mountPoint}/ollama" else "/var/lib/ollama"} 0755 root root -"
      ];
    })

    # --- Desktop ------------------------------------------------------------
    (lib.mkIf cfg.desktop {
      environment.systemPackages = packages.desktopForProfile cfg.profile
        # Hex (voice dictation) comes from its own flake input.
        ++ [ inputs.hex.packages.${pkgs.stdenv.hostPlatform.system}.default ];

      fonts.packages = [
        pkgs.nerd-fonts.jetbrains-mono
        # Picked from the google/fonts repo by family name.
        (pkgs.google-fonts.override {
          fonts = [ "Inter" "Roboto" "Montserrat" "Space Grotesk" ];
        })
      ];

      programs.steam.enable = cfg.profile == "personal";

      # mDNS (UDP 5353) for Snapmaker Orca (personal desktops) to find the
      # Snapmaker U1 printer on the LAN. Orca multicasts a query and the
      # printer answers to 224.0.0.251:5353; the firewall doesn't count those
      # answers as replies, so without this the U1 never shows up in Orca's
      # Device tab (and the U1 has no manual "connect" button).
      networking.firewall.allowedUDPPorts = lib.mkIf (cfg.profile == "personal") [ 5353 ];

      # nix-ld: a loader shim at /lib64/ld-linux-x86-64.so.2 so prebuilt Linux
      # binaries run unmodified. Needed by Snapmaker Orca's bundled Snapmaker
      # Connect helper (a compiled Dart program that patchelf would corrupt;
      # see pkgs/snapmaker-orca.nix), which is how Orca talks to the U1.
      programs.nix-ld.enable = cfg.profile == "personal";

      # Tailscale daemon + CLI; run `sudo tailscale up` once to log in.
      services.tailscale.enable = true;
    })
  ];
}
