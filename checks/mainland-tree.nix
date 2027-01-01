# The Mainland source tree must not name what it leaves out.
#
# flake.nix calls this with the filtered tree (cobaltSourceDistCN) and refuses to evaluate a Mainland
# configuration while the list returned here is not empty. This file is itself one of the global-only
# files (my/global.nix), so the tree it checks carries neither the rule nor the word list.
#
# Result: a list of strings "<file>: <word>", empty when the tree is clean.
{
  lib,
  tree,
}: let
  root = toString tree;
  # Text only: a Nix string cannot hold a NUL byte, and the lock file is input names and hashes.
  binary = [".png" ".jpg" ".jpeg" ".webp" ".svg" ".ico" ".icns" ".age" ".gpg" ".lock"];
  files =
    builtins.filter (f: !(lib.any (ext: lib.hasSuffix ext f) binary))
    (map toString (lib.filesystem.listFilesRecursive tree));
  # A file's name relative to the tree. It is used as an attribute name below, which may not carry
  # the tree's store-path context.
  rel = f: builtins.unsafeDiscardStringContext (lib.removePrefix "${root}/" f);

  # Matched anywhere, in lower case.
  phrases = [
    # the proxy and its relatives
    "mihomo"
    "metacubexd"
    "clash meta"
    "clash-meta"
    "clashmeta"
    "example.cm.min"
    "v2ray"
    "sing-box"
    "shadowsocks"
    "naiveproxy"
    "hysteria"
    # VPN clients
    "proton-vpn"
    "protonvpn"
    "proton vpn"
    "wireguard"
    "openvpn"
    "openconnect"
    "strongswan"
    "ipsec"
    # the kill switch
    "killswitch"
    "kill-switch"
    "kill switch"
    # Tor
    "tor-browser"
    "tor browser"
    "torbrowser"
    "torsocks"
    "obfs4"
    ".onion"
    # the wallet browser
    "wallet-browser"
    "walletbrowser"
    "wallet browser"
    "wallet's chrome"
    "rabby"
    "phantom wallet"
    "chromedev"
    # the Flatpak messengers
    "org.signal"
    "signal-desktop"
    "telegram"
    "im.riot"
    "io.element"
    "element-desktop"
  ];
  # Short words that also occur inside other words and inside hashes: matched only when no letter or
  # digit stands directly before or after them.
  words = ["tor" "vpn" "i2p" "xray"];

  # What a file may say all the same, with the reason.
  allowed = {
    # The overlay that takes the VPN plug-ins out of the Plasma network applet has to name what it removes.
    "modules/nixos/desktop-kde.nix" = ["vpn" "openvpn" "openconnect" "strongswan" "ipsec"];
  };

  hasPhrase = phrase: text: builtins.replaceStrings [phrase] [""] text != text;
  hasWord = word: text: builtins.length (builtins.split "(^|[^a-z0-9])${word}($|[^a-z0-9])" text) > 1;

  findingsIn = f: let
    name = rel f;
    text = lib.toLower (builtins.readFile f);
    hits =
      builtins.filter (p: hasPhrase p text) phrases
      ++ builtins.filter (w: hasWord w text) words;
  in
    map (h: "${name}: ${h}") (builtins.filter (h: !(builtins.elem h (allowed.${name} or []))) hits);
in
  lib.concatMap findingsIn files
