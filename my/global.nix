# What only the global edition has. This file is not part of the Mainland source tree, and its
# absence is what marks a tree as the Mainland one: my/default.nix then forces `features.mainland` on,
# whatever my/private.nix says.
{
  # Dock entries of the programs listed below (my/public.nix puts them in their places).
  dock = {
    browsers = ["tor-browser.desktop"];
    messengers = [
      "org.signal.Signal.desktop"
      "im.riot.Riot.desktop"
      "org.telegram.desktop.desktop"
    ];
    # Entries that depend on a feature switch (home/modules/plasma.nix adds each after `after`, or at
    # the end when the dock has no such entry). The wallet's Chrome is a Flatpak
    # (modules/nixos/wallet-browser.nix); it joins the dock behind the other browsers.
    optional = [
      {
        feature = "walletBrowser";
        desktop = "com.google.ChromeDev.desktop";
        after = "tor-browser.desktop";
      }
    ];
  };

  # Settings of global-only modules, merged into `my` by my/public.nix; my/private.nix can override them.
  # Feature switches of this edition, both off unless my/private.nix turns them on:
  #   features.walletBrowser = true;   the wallet's Chrome (modules/nixos/wallet-browser.nix)
  #   features.killSwitch = true;      nothing leaves while the proxy is down (hardening/killswitch.nix)
  settings = {
    # Extensions of the wallet's Chrome, by Chrome Web Store id.
    walletBrowser.extensions = [
      "acmacodkjbdgmoleebolmdjonilkdbch"
      "bfnaelmomeimhlpmgjnjophhpkkoljpa"
    ]; # Rabby Wallet (rabby.io) / Phantom Wallet
  };

  # The files flake.nix leaves out of the Mainland source tree (cobaltSourceDistCN), relative to the
  # repository root. Kept here so that no file of that tree has to name them. Every import of one of
  # them is guarded with `pathExists`.
  files = [
    "my/global.nix"
    "pkgs/global.nix"
    "home/modules/packages-global.nix"
    "modules/nixos/global-edition.nix"
    "modules/nixos/proxy.nix"
    "modules/nixos/tor.nix"
    "modules/nixos/messaging.nix"
    "modules/nixos/wallet-browser.nix"
    "modules/nixos/hardening/killswitch.nix"
    "modules/nixos/hardening/sandbox-global.nix"
    "example.CM.min.yaml"
    # What scripts/install.sh needs to know about the global edition: account names its services take,
    # and a line for the installer's closing summary.
    "scripts/install.global-usernames"
    "scripts/install.global-notes"
    # The rule that keeps the Mainland tree from naming what it leaves out, and the release tool whose
    # own check list names it.
    "checks/mainland-tree.nix"
    "scripts/export-corresponding-sources.sh"
    # The README and the repository's own pages describe the global edition.
    "README.md"
    ".github"
  ];
}
