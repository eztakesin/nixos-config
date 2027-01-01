# mihomo (TUN) as the primary egress. Global edition only: this file is not part of the Mainland source
# tree (flake.nix, cobaltSourceDistCN), and modules/nixos/default.nix imports it only when it exists.
# mihomo/firewall interplay verified against nixpkgs 55bfb4d (services.mihomo) and sing-tun v0.4.27.
#
# Inert until the encrypted profile secrets/mihomo.yaml exists. When it does:
#   - DNS: plain port-53 queries, which the TUN's dns-hijack hands to mihomo's own resolver (fake-ip, what
#     makes domain-based routing rules work); mihomo forwards them encrypted (DoH) to the resolvers in its
#     profile. DNS-over-TLS must stay off in this mode: port-853 traffic would bypass the hijack. If mihomo
#     is stopped, these queries leave unencrypted, unless the kill-switch (hardening/killswitch.nix, opt-in:
#     my.features.killSwitch) is on, which then drops them. Local DNSSEC validation stays off: mihomo's
#     fake-ip answers are synthetic and carry no signatures.
#   - Firewall: with the firewall on, the `system`/`mixed` TUN stacks need the TUN device trusted (mihomo
#     docs), and reverse-path filtering has to exempt it (TUN auto-route). mihomo's local ports stay
#     loopback-only.
{
  config,
  my,
  lib,
  pkgs,
  ...
}:
let
  mihomoSecret = ../../secrets/mihomo.yaml;
  haveMihomo = builtins.pathExists mihomoSecret && !((my.features or { }).mainland or false);
  tunDevice = "Meta"; # must match `tun.device` in the mihomo config
  hostKey = my.hostKey or true; # false: no key on the machine (secrets.nix)
  openProfile = "/run/mihomo-profile/config.yaml";
in
lib.mkIf haveMihomo {
  services.resolved.settings.Resolve = {
    DNS = lib.mkForce [
      "9.9.9.9"
      "149.112.112.112"
      "2620:fe::fe"
    ];
    DNSOverTLS = lib.mkForce false;
  };

  networking.firewall = {
    trustedInterfaces = [ tunDevice ];
    extraReversePathFilterRules = ''iifname "${tunDevice}" accept'';
  };

  # Config = sops secret (it holds node credentials). `configFile` takes the absolute /run/secrets path as
  # a string, so it is NOT copied into the world-readable store. TUN mode grants CAP_NET_ADMIN and exposes
  # /dev/net/tun; the service stays DynamicUser + sandboxed, with state in /var/lib/private/mihomo
  # (persisted). The dashboard is served locally via -ext-ui.
  #
  # With my.hostKey = false nobody opens the profile at boot, and mihomo waits. `mihomo-unlock`, once after
  # login, opens it with a YubiKey (PIN, touch) into /run, which is memory, and starts mihomo. Until then DNS
  # goes out unencrypted, or not at all with the kill-switch on. The file must be made for the YubiKeys and
  # the paper key only (.sops.yaml without the host's key).
  sops.secrets."mihomo.yaml" = lib.mkIf hostKey {
    sopsFile = mihomoSecret;
    format = "yaml";
    key = ""; # whole file
    restartUnits = [ "mihomo.service" ];
  };
  services.mihomo = {
    enable = true;
    tunMode = true;
    configFile = if hostKey then config.sops.secrets."mihomo.yaml".path else openProfile;
    webui = pkgs.metacubexd;
  };
  systemd.services.mihomo = lib.mkIf (!hostKey) {
    unitConfig.ConditionPathExists = openProfile;
  };
  environment.systemPackages = lib.optional (!hostKey) (
    pkgs.writeShellApplication {
      name = "mihomo-unlock";
      runtimeInputs = with pkgs; [
        age-plugin-yubikey
        coreutils
        sops
      ];
      text = ''
        # First all of it, then the file: a wrong PIN must not leave an empty profile.
        profile=$(sops -d ${mihomoSecret})
        printf '%s\n' "$profile" | sudo sh -c 'umask 077; mkdir -p ${dirOf openProfile} && cat >${openProfile}.new && mv ${openProfile}.new ${openProfile}'
        sudo systemctl restart mihomo.service
        systemctl is-active mihomo.service
      '';
    }
  );
}
