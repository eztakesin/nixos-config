# Mainland China compliant redistributable edition (`cobalt-dist-cn` / `images.installer-dist-cn`).
# Physically omits Tor (daemon, torsocks, Tor Browser), Proton VPN, mihomo/metacubexd, and auto-installed
# Flathub messengers (Signal, Element, Telegram). Deliberately ignores `../private.nix`.
let
  dist = import ./dist.nix;
  excludedDockEntries = [
    "tor-browser.desktop"
    "org.signal.Signal.desktop"
    "im.riot.Riot.desktop"
    "org.telegram.desktop.desktop"
  ];
in
  dist
  // {
    features = dist.features // {
      mainland = true;
    };
    desktop = dist.desktop // {
      dock = builtins.filter (e: !(builtins.elem e excludedDockEntries)) dist.desktop.dock;
    };
  }
