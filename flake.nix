{
  description = "Machine setup: CLI package sets per profile";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  # Hex (voice dictation) is not in nixpkgs; it keeps its own nixpkgs pin.
  inputs.hex.url = "github:anomalyco/hex";
  # agent-status. For local development use
  # "git+file:///home/jon/projects/agent-status-collector" instead.
  inputs.agent-status.url = "github:JonGanz/agent-status-collector";
  inputs.agent-status.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { self, nixpkgs, ... }@inputs:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];

      # Overlay adding pkgs.agent-status, so packages.nix can list it like any
      # other package (for both the Nix bundles and NixOS hosts).
      agentStatusOverlay = final: _prev: {
        agent-status = inputs.agent-status.packages.${final.stdenv.hostPlatform.system}.default;
      };
      overlays = [ agentStatusOverlay ];

      # forAllSystems f: build f(pkgs) for each system in `systems`.
      # Unfree packages (e.g. claude-code) are allowed on purpose.
      forAllSystems = f:
        nixpkgs.lib.genAttrs systems (system:
          f (import nixpkgs { inherit system; config.allowUnfree = true; inherit overlays; }));

      # mkEnv: one installable environment named setup-<name>. bootstrap greps
      # for that name to tell whether the profile is already installed.
      # The package lists themselves live in packages.nix.
      mkEnv = pkgs: name: extra:
        pkgs.buildEnv {
          name = "setup-${name}";
          paths = (import ./packages.nix pkgs).base ++ extra;
        };

      # Every directory in machines/ (except ones starting with "_") is a NixOS
      # host, built from nixos/default.nix plus that directory.
      hostNames = builtins.filter (name: !(nixpkgs.lib.hasPrefix "_" name))
        (builtins.attrNames
          (nixpkgs.lib.filterAttrs (_: type: type == "directory")
            (builtins.readDir ./machines)));
    in
    {
      # Installed with: nix profile install .#personal  (or .#work)
      packages = forAllSystems (pkgs: rec {
        personal = mkEnv pkgs "personal" (import ./packages.nix pkgs).personal;
        work = mkEnv pkgs "work" (import ./packages.nix pkgs).work;
        optional = mkEnv pkgs "optional" (import ./packages.nix pkgs).optional;
        default = personal;
      });

      # Built with: sudo nixos-rebuild switch --flake .#<directory name>
      nixosConfigurations = nixpkgs.lib.genAttrs hostNames (name:
        nixpkgs.lib.nixosSystem {
          specialArgs = { inherit inputs; };
          modules = [ ./nixos ./machines/${name} { nixpkgs.overlays = overlays; } ];
        });
    };
}
