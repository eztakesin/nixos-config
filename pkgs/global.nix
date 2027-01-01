# Sandbox wrappers for programs that only the global edition installs. Not part of the Mainland source
# tree (flake.nix, cobaltSourceDistCN); pkgs/default.nix loads this file only when it exists.
{
  pkgs,
  lib,
  mkBwrapApp,
  desktopRo,
}:
lib.optionalAttrs pkgs.stdenv.hostPlatform.isx86_64 {
  # Tor Browser (x86_64 only in nixpkgs). Its state lives in "~/.tor project" (the nixpkgs package marks
  # itself as a packaged app); its bundled tor runs inside the same sandbox.
  tor-browser-bwrap = mkBwrapApp {
    pname = "tor-browser";
    package = pkgs.tor-browser;
    program = "${pkgs.tor-browser}/bin/tor-browser";
    binName = "tor-browser";
    network = true;
    gpu = true;
    audio = true;
    downloads = true;
    homeDirs = [
      ".tor project"
      ".cache/tor project"
    ];
    homeDirsRo = desktopRo;
  };
}
