# The modules that exist only in the global edition. This file and everything it imports are absent
# from the Mainland source tree (the list is `files` in my/global.nix); ./default.nix imports it only
# when it exists.
{
  imports = [
    ./messaging.nix # Signal, Element and Telegram as confined Flatpaks, and the Flatpak module itself
    ./wallet-browser.nix # opt-in (my.features.walletBrowser): a Flatpak browser for a wallet only
    ./proxy.nix # mihomo (TUN) as the primary egress; inert until its secret exists
    ./hardening/killswitch.nix # opt-in (my.features.killSwitch): nothing leaves while the proxy is down
    ./tor.nix # Tor Browser, a local Tor client and torsocks
  ];
}
