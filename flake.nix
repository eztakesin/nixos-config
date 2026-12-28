{
  description = "Hardened, privacy-first NixOS — FDE (LUKS2 + detached header on USB) + YubiKey FIDO2 + Secure Boot (lanzaboote) + impermanence. Host: cobalt (Acer A315-24P). Docs: https://nixos.ssf.network";

  inputs = {
    # Userspace + kernel channel: unstable, for the latest software (security fixes land first) and a
    # recent kernel (the MT7902 driver needs Linux 7.1+).
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative KDE Plasma settings for the operator's home: wallpaper, theme, panels, KWin keys.
    # Writes the user's KDE config files key by key (kwriteconfig) instead of replacing them, so Plasma
    # keeps working on its own settings. https://github.com/nix-community/plasma-manager
    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # Declarative disk layout (partitions + LUKS2 + LVM + btrfs subvols). Single source of truth
    # the one-click installer consumes. https://github.com/nix-community/disko
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Ephemeral root ("erase your darlings") for data-minimization; auditable, unlike a hand-rolled
    # /var. https://github.com/nix-community/impermanence  https://grahamc.com/blog/erase-your-darlings/
    impermanence.url = "github:nix-community/impermanence";

    # Secure Boot via signed UKIs. Pinned to a RELEASED tag (not a floating branch) per research.
    # v1.2.0 (2026-09-26). https://github.com/nix-community/lanzaboote
    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.2.0";
      # NOT following our nixpkgs. lanzaboote CI pushes lzbt + the UEFI stub to the nix-community cache for
      # the nixpkgs in ITS flake.lock; matching that exactly makes them cache hits — which matters because
      # the stub cannot be built on the emulated builder on the Mac (rustc SIGSEGV in qemu-user). A plain
      # un-follow re-locks the branch head, so the rev is pinned explicitly. When bumping lanzaboote, copy
      # the nixpkgs rev from its flake.lock: nix flake metadata --json github:nix-community/lanzaboote/<tag>
      inputs.nixpkgs.url = "github:NixOS/nixpkgs/20b1ddd1aa5ace70c9468305030aa4f9ef79671b";
    };

    # Secrets at rest. YubiKey-PIV age + offline paper recovery. https://github.com/Mic92/sops-nix
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Generic AMD-laptop tuning. No module exists for the A315-24P, so we compose common-* modules.
    # https://github.com/NixOS/nixos-hardware
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # oxalica's Rust overlay (nightly toolchains; matches the operator's existing kit).
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative Flatpak (remotes, packages, overrides) for the portal-confined apps.
    # https://github.com/gmodena/nix-flatpak
    nix-flatpak.url = "github:gmodena/nix-flatpak";

    # NOTE: oxalica's "optional private flake" trick (a local-path `secrets` input layering
    # host hardware IDs and other personal specifics, guarded by `inputs ? secrets`) can be added later so the
    # public config stays buildable and auditable without leaking specifics. Not wired yet.
  };

  outputs = inputs @ {
    self,
    nixpkgs,
    ...
  }: let
    inherit (nixpkgs) lib;

    # Project-global data (identity, keys, hostnames) injected into every eval via specialArgs.
    # Adopted from oxalica: a plain data attrset, decoupled from the module graph.
    # - `my` (via my/default.nix): clean MIT baseline `my/public.nix` merged with local `my/private.nix`.
    # - `myDist` / `myDistCN`: clean redistributable editions that physically ignore `my/private.nix`.
    my = import ./my;
    myDist = import ./my/editions/dist.nix;
    myDistCN = import ./my/editions/dist-cn.nix;

    # Unfree packages a distributable image may carry: ONLY those whose every licence allows redistribution
    # (CPU microcode, Linux firmware). Any proprietary app fails evaluation immediately instead of slipping in.
    redistributableOnly = pkg:
      lib.all (l: (l.free or true) || (l.redistributable or false)) (lib.toList (pkg.meta.license or []));
    unfreeConfig = m:
      if (m.features or {}).distributable or false
      then {allowUnfreePredicate = redistributableOnly;}
      else {allowUnfree = true;};

    # Base configuration tree filter: strips VCS metadata, git-ignored docs/site/Business directories,
    # commercial profiles, VM disks, and build results so they never enter `/nix/store`.
    cobaltBaseFiles = lib.fileset.difference ./. (
      lib.fileset.unions (
        map lib.fileset.maybeMissing [
          ./.git
          ./.direnv
          ./.claude
          ./.cursor
          ./docs
          ./site
          ./Business
          ./business
          ./my/commercial
          ./nixos-config
          ./vm
          ./result
        ]
      )
    );

    # 1. Operator's own installer source tree (keeps local my/private.nix, .sops.yaml and secrets/ for `path:.`).
    cobaltSource = lib.fileset.toSource {
      root = ./.;
      fileset = cobaltBaseFiles;
    };

    # 2. Redistributable source tree for images handed to others: physically strips operator `.sops.yaml`
    #    (keeping recipient-free `.sops.example.yaml`), `my/private.nix`, private wallpapers, and `secrets/`.
    cobaltDistFiles = lib.fileset.difference cobaltBaseFiles (
      lib.fileset.unions (
        map lib.fileset.maybeMissing [
          ./.sops.yaml
          ./my/private.nix
          ./my/wallpaper.png
          ./my/wallpaper.jpg
          ./my/wallpaper.jpeg
          ./my/wallpaper.webp
          ./secrets
        ]
      )
    );
    cobaltSourceDist = lib.fileset.toSource {
      root = ./.;
      fileset = cobaltDistFiles;
    };

    # 3. Mainland China redistributable source tree: additionally omits the proxy profile skeleton
    #    and the Tor / proxy kill-switch source files themselves.
    cobaltSourceDistCN = lib.fileset.toSource {
      root = ./.;
      fileset = lib.fileset.difference cobaltDistFiles (
        lib.fileset.unions (
          map lib.fileset.maybeMissing [
            ./example.CM.min.yaml
            ./modules/nixos/tor.nix
            ./modules/nixos/hardening/killswitch.nix
          ]
        )
      );
    };

    systems = ["x86_64-linux" "aarch64-linux"];
    forAllSystems = lib.genAttrs systems;

    pkgsFor = system:
      import nixpkgs {
        inherit system;
        overlays = [
          inputs.rust-overlay.overlays.default
          (import ./pkgs/backports) # temporary: fcitx5-mozc 3.35 until the pinned nixpkgs carries it
        ];
        # TODO: narrow to an explicit allowlist predicate for supply-chain hygiene.
        config.allowUnfree = true;
      };

    # Host factory. specialArgs carries the pinned inputs, the `my` data namespace, and custom pkgs.
    mkSystem = {
      hostName,
      system ? "x86_64-linux",
      extraModules ? [],
      my' ? my,
    }:
      lib.nixosSystem {
        inherit system;
        specialArgs = {
          inherit inputs;
          my = my';
          mypkgs = self.packages.${system};
        };
        modules =
          [
            inputs.disko.nixosModules.disko
            inputs.impermanence.nixosModules.impermanence
            inputs.lanzaboote.nixosModules.lanzaboote
            inputs.sops-nix.nixosModules.sops
            inputs.home-manager.nixosModules.home-manager
            {
              nixpkgs.overlays = [
                inputs.rust-overlay.overlays.default
                (import ./pkgs/backports) # temporary, see pkgs/backports/default.nix
              ];
              nixpkgs.config = unfreeConfig my';
            }
            {networking.hostName = lib.mkDefault hostName;}
            ./hosts/${hostName}
          ]
          ++ extraModules;
      };
  in {
    nixosConfigurations = {
      cobalt = mkSystem {hostName = "cobalt";};

      # Clean redistributable systems for images handed to others (physically ignore my/private.nix).
      cobalt-dist = mkSystem {
        hostName = "cobalt";
        my' = myDist;
      };
      cobalt-dist-cn = mkSystem {
        hostName = "cobalt";
        my' = myDistCN;
      };

      # Offline-capable live installer carrying the full cobalt closure. Not built via mkSystem: a live
      # image must not import the hardened host modules (see installer/default.nix).
      installer = lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {
          inherit inputs my self cobaltSource;
          cobaltSystem = self.nixosConfigurations.cobalt;
          cobaltEdition = "cobalt";
          rescueSystem = self.nixosConfigurations.rescue;
        };
        modules = [./installer];
      };

      installer-dist = lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {
          inherit inputs self;
          cobaltSource = cobaltSourceDist;
          my = myDist;
          cobaltSystem = self.nixosConfigurations.cobalt-dist;
          cobaltEdition = "cobalt-dist";
          rescueSystem = self.nixosConfigurations.rescue;
        };
        modules = [./installer];
      };

      installer-dist-cn = lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {
          inherit inputs self;
          cobaltSource = cobaltSourceDistCN;
          my = myDistCN;
          cobaltSystem = self.nixosConfigurations.cobalt-dist-cn;
          cobaltEdition = "cobalt-dist-cn";
          rescueSystem = self.nixosConfigurations.rescue;
        };
        modules = [./installer];
      };

      # Anonymous rescue system that install.sh writes to the key stick (installer/rescue.nix): no part of
      # the configuration, so a lost stick does not tell whose it is.
      rescue = lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {inherit inputs;};
        modules = [./installer/rescue.nix];
      };

      rescue-arm64 = lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = {inherit inputs;};
        modules = [./installer/rescue.nix];
      };

      # ARM64 VM hosts & installers (aarch64-linux: Apple Silicon VMs, UTM, QEMU, Ampere).
      cobalt-arm64 = mkSystem {
        hostName = "cobalt-arm64";
        system = "aarch64-linux";
      };
      cobalt-arm64-dist = mkSystem {
        hostName = "cobalt-arm64";
        system = "aarch64-linux";
        my' = myDist;
      };
      cobalt-arm64-dist-cn = mkSystem {
        hostName = "cobalt-arm64";
        system = "aarch64-linux";
        my' = myDistCN;
      };

      installer-arm64 = lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = {
          inherit inputs my self cobaltSource;
          cobaltSystem = self.nixosConfigurations.cobalt-arm64;
          cobaltEdition = "cobalt-arm64";
          rescueSystem = self.nixosConfigurations.rescue-arm64;
        };
        modules = [./installer];
      };

      installer-arm64-dist = lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = {
          inherit inputs self;
          cobaltSource = cobaltSourceDist;
          my = myDist;
          cobaltSystem = self.nixosConfigurations.cobalt-arm64-dist;
          cobaltEdition = "cobalt-arm64-dist";
          rescueSystem = self.nixosConfigurations.rescue-arm64;
        };
        modules = [./installer];
      };

      installer-arm64-dist-cn = lib.nixosSystem {
        system = "aarch64-linux";
        specialArgs = {
          inherit inputs self;
          cobaltSource = cobaltSourceDistCN;
          my = myDistCN;
          cobaltSystem = self.nixosConfigurations.cobalt-arm64-dist-cn;
          cobaltEdition = "cobalt-arm64-dist-cn";
          rescueSystem = self.nixosConfigurations.rescue-arm64;
        };
        modules = [./installer];
      };
    };

    # nix build .#images.installer  →  result/iso/cobalt-installer.iso
    images.installer = self.nixosConfigurations.installer.config.system.build.isoImage;
    images.installer-dist = self.nixosConfigurations.installer-dist.config.system.build.isoImage;
    images.installer-dist-cn = self.nixosConfigurations.installer-dist-cn.config.system.build.isoImage;
    images.installer-arm64 = self.nixosConfigurations.installer-arm64.config.system.build.isoImage;
    images.installer-arm64-dist = self.nixosConfigurations.installer-arm64-dist.config.system.build.isoImage;
    images.installer-arm64-dist-cn = self.nixosConfigurations.installer-arm64-dist-cn.config.system.build.isoImage;
    # nix build .#images.installer-uki  →  result/cobalt-installer.efi — the installer's Unified Kernel
    # Image, booted directly by the QEMU rehearsal (scripts/vm-rehearsal.sh, COBALT_VM_UKI).
    images.installer-uki = self.nixosConfigurations.installer.config.system.build.uki;
    # The rescue system for the key stick, as an ISO and as a UKI. Both are embedded in the installer image
    # under /rescue/; scripts/install.sh writes them to the key stick.
    images.rescue = self.nixosConfigurations.rescue.config.system.build.isoImage;
    images.rescue-arm64 = self.nixosConfigurations.rescue-arm64.config.system.build.isoImage;
    images.rescue-uki = self.nixosConfigurations.rescue.config.system.build.uki;

    # Custom packages + per-app bubblewrap sandbox wrappers. Exposed here and injected as `mypkgs`.
    packages = forAllSystems (
      system:
        import ./pkgs {
          pkgs = pkgsFor system;
          inherit inputs lib;
        }
    );

    # Tooling for working on this repo (secrets, disk, formatting, dead-code lints).
    devShells = forAllSystems (
      system: let
        pkgs = pkgsFor system;
      in {
        default = pkgs.mkShell {
          packages = with pkgs; [
            nvfetcher
            sops
            age
            ssh-to-age
            disko
            sbctl
            nixpkgs-fmt
            deadnix
            statix
          ];
        };
      }
    );

    formatter = forAllSystems (system: (pkgsFor system).nixpkgs-fmt);
  };
}
