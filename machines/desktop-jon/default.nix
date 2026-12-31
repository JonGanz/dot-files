# Template for a new NixOS host. Directories starting with "_" are ignored by
# the flake; copy this one to add a machine:
#
#   cp -r machines/_template machines/<name>
#   cp /etc/nixos/configuration.nix /etc/nixos/hardware-configuration.nix machines/<name>/
#   git add machines/<name>          # flakes only see files git knows about
#   sudo nixos-rebuild switch --flake .#<name>
#
# <name> is just the flake's label for this host. The real hostname still comes
# from configuration.nix (networking.hostName).
{ ... }:
{
  # The installer's config: bootloader, hostname, your user, locale, desktop, and
  # its own import of hardware-configuration.nix.
  imports = [ ./configuration.nix ];

  # Settings from nixos/default.nix. See that file for all options.
  setup.profile = "personal"; # "personal" or "work" (required; pick one)
  # setup.desktop = false;    # headless host: keep the installer's desktop, add no KDE/GUI apps
  setup.nvidia = true;        # proprietary NVIDIA driver (open modules, Turing+ e.g. RTX 3070) and 32-bit GL for Steam
  # setup.models.enable = true;                          # mount a partition for LLM models
  # setup.models.device = "/dev/disk/by-label/models";   # required with models.enable
  # setup.models.owner = "<your-user>";                  # owner of /models (default root)
  # setup.models.mountPoint = "/models";                 # default; fsType defaults to ext4
  # setup.ollama.enable = true;                          # pinned Ollama docker container on 127.0.0.1:11434 (GPU if setup.nvidia)

  # Steam library partition (ext4, kept from the previous install). nofail:
  # boot carries on if the disk is missing instead of dropping to emergency mode.
  fileSystems."/steam" = {
    device = "/dev/disk/by-label/steam";
    fsType = "ext4";
    options = [ "nofail" ];
  };
}
