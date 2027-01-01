# Home packages that only the global edition installs. Not part of the Mainland source tree
# (flake.nix, cobaltSourceDistCN); packages.nix loads this file only when it exists.
{pkgs}: [
  pkgs.proton-vpn
]
