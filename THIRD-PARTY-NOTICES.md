# Third-party notices

The files written for this repository are under the MIT License (see `LICENSE`).
This file lists what in the repository, and in the images built from it, comes
from other people and stays under their terms. The MIT License of this
repository does not change any of those terms.

## 1. Material stored in this repository

### NixOS snowflake (`.github/logo-light.svg`, `.github/logo-dark.svg`)

- Title: NixOS Logo
- Authors: Simon Frankau, Tim Cuthbertson, and Daniel Baker
- Source: https://github.com/NixOS/branding (and https://github.com/NixOS/nixos-artwork/tree/master/logo)
- Licence: Creative Commons Attribution 4.0 International,
  https://creativecommons.org/licenses/by/4.0/
- Changes: recoloured in the colours of the transgender flag.

The NixOS name and logo are also trademarks of the NixOS Foundation. This
project is not affiliated with, sponsored by or endorsed by the NixOS
Foundation.

### Package definitions backported from nixpkgs (`pkgs/backports/`)

- `fcitx5-mozc/package.nix`, `merge-ut-dictionaries/package.nix`, `mozc/package.nix`
- Source: https://github.com/NixOS/nixpkgs (copied unchanged from commit `0abfc85`;
  named at the top of each file)
- Licence: MIT, under nixpkgs' `COPYING`:

  > Copyright (c) 2003-2026 Eelco Dolstra and the Nixpkgs/NixOS contributors

## 2. Works that the build downloads (not stored in this repository)

| Work | Used by | Author / source | Licence |
|---|---|---|---|
| Itchy Plasma theme | `pkgs/itchy-kde-theme.nix` | jomada, https://gitlab.com/jomada/Itchy | MIT (repository); parts name GPL-3.0-or-later, LGPL and CC BY-SA 4.0 (wallpapers) |
| apple_cursor | `pkgs/cursor-macos-transflag.nix` | ful1e5, https://github.com/ful1e5/apple_cursor | GPL-3.0; nixpkgs also marks it unfree as possibly derived from Apple's designs. Disabled by default and excluded from `cobalt-dist` / `cobalt-dist-cn` images. |
| Zafiro icons | `modules/nixos/desktop-kde.nix` | zayronxio | GPL-3.0 (as packaged in nixpkgs) |
| Catppuccin themes (SDDM, fcitx5) | several modules | Catppuccin, https://github.com/catppuccin | MIT |
| Login screen wallpaper (`nixos-wallpaper-catppuccin-*.png`; it shows the NixOS logo, see section 1) | `modules/nixos/desktop-kde.nix` | NixOS artwork, https://github.com/NixOS/nixos-artwork | CC BY-SA 4.0 |
| Default desktop wallpaper | `my/public.nix` (`desktop.wallpaper`) | Made by the project author (generated with Midjourney) | Distributed as part of this project |

## 3. Images built from this repository

An installer image contains the complete system: several thousand packages from
nixpkgs, each under its own licence (GPL, LGPL, MPL, AGPL, BSD, MIT, Apache, OFL
and others). The licences of the packages the configuration installs directly can
be listed with:

    # system packages
    nix eval --json .#nixosConfigurations.cobalt-dist.config.environment.systemPackages \
      --apply 'ps: map (p: { name = p.name; license = p.meta.license or null; }) ps'
    # the operator account's packages
    nix eval --json .#nixosConfigurations.cobalt-dist.config.home-manager.users.operator.home.packages \
      --apply 'ps: map (p: { name = p.name; license = p.meta.license or null; }) ps'

These two lists do not include the libraries those packages depend on.

The default public configuration (`my/public.nix`) and images offered to other
people (`cobalt-dist`, `cobalt-dist-cn` in `flake.nix`) enforce
`allowUnfreePredicate = redistributableOnly`: they contain no package whose
licence forbids redistribution. They do contain firmware and CPU microcode that
is redistributable but not free software (`linux-firmware`, `amd-ucode`,
`sof-firmware`), under the licence files shipped inside those packages.

### Source code

For every binary in an image, the exact source is fixed by `flake.lock` and the
package definitions it points to. A lock file is a pointer to the source, not
the source.

No image has been published yet. When one is, the sources it was built from are
published next to it, at <https://cobalt.ssf.network/source/>, together with a
`SHA256SUMS` file that lists the image and the source archive, and a detached
OpenPGP signature of that file. The archive is written by
`scripts/export-corresponding-sources.sh` and contains, for the build graph of
the published image:

- every source the build downloaded: upstream archives, patches and source
  checkouts (the fixed-output derivations of the graph);
- the patches and build scripts kept inside nixpkgs and inside this repository;
- the source trees of the flake's inputs, as locked;
- the configuration tree the image carries.

A few packages are repackaged by nixpkgs from an upstream binary. For those the
archive holds the binary that was fetched, and `SOURCES-MANIFEST.tsv` in the
archive names it; their source has to be obtained from the upstream project.
