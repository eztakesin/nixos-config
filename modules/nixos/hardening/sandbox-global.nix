# AppArmor profile of Tor Browser's sandbox wrapper. Global edition only: this file is not part of the
# Mainland source tree (flake.nix, cobaltSourceDistCN); sandbox.nix loads it only when it exists and
# passes in the pieces the profile shares with Firefox's.
{
  lib,
  my,
  mypkgs,
  browserCommon,
  closure,
}:
lib.optionalAttrs (mypkgs ? tor-browser-bwrap && !((my.features or { }).mainland or false)) {
  tor-browser-bwrap =
    let
      tbb = "${mypkgs.tor-browser-bwrap.passthru.package}/share/tor-browser";
    in
    ''
      abi <abi/4.0>,
      include <tunables/global>
      profile tor-browser-bwrap ${tbb}/firefox {
        ${browserCommon}
        include "${closure "tor-browser" [ mypkgs.tor-browser-bwrap.passthru.package ]}"
        ${tbb}/** mrix,
        owner "@{HOME}/.tor project/**" rwlk,
        owner "@{HOME}/.cache/tor project/**" rwlk,
      }
    '';
}
