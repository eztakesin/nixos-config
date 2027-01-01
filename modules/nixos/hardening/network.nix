# Network layer: NetworkManager on the iwd backend, MAC/IPv6 address privacy, nftables firewall
# (default-deny inbound) and systemd-resolved. The global edition replaces the two DNS settings marked
# below from a module of its own.
{ ... }:
{
  # ── Wi-Fi / Ethernet ──────────────────────────────────────────────────────────
  networking.networkmanager = {
    enable = true;
    wifi.backend = "iwd";
    # Under the iwd backend NetworkManager's own Wi-Fi MAC randomisation is inactive; it is configured in
    # iwd below. Ethernet is still NM's job.
    ethernet.macAddress = "random";
    dns = "systemd-resolved";
    # Do not announce our hostname to DHCP servers.
    settings.connection = {
      "ipv4.dhcp-send-hostname" = false;
      "ipv6.dhcp-send-hostname" = false;
    };
  };
  # NetworkManager pulls in ModemManager (mkDefault in nixpkgs networkmanager.nix). This laptop has no
  # cellular modem; one daemon less that probes serial and USB devices.
  networking.modemmanager.enable = false;
  networking.wireless.iwd = {
    enable = true;
    settings = {
      General = {
        # Per-network stable random MAC: a different address on every SSID, stable within one, so DHCP
        # leases and captive portals keep working. ("once" = random per boot.)
        AddressRandomization = "network";
        AddressRandomizationRange = "full";
      };
      Scan.DisablePeriodicScan = false;
    };
  };
  # Prefer rotating temporary IPv6 addresses for outbound traffic (no EUI-64 derived from the MAC).
  networking.tempAddresses = "enabled";

  # ── DNS ──────────────────────────────────────────────────────────────────────
  # systemd-resolved sends every query to Quad9 (resolvers pushed by DHCP are not used), as DNS-over-TLS
  # with the certificate checked against dns.quad9.net. If port 853 is blocked, name resolution fails
  # instead of falling back to plain DNS.
  # DNSSEC: Quad9 validates signatures upstream; local validation stays off.
  # https://www.freedesktop.org/software/systemd/man/latest/resolved.conf.html  https://www.quad9.net/service/service-addresses-and-features/
  services.resolved = {
    enable = true;
    settings.Resolve = {
      DNS = [
        "9.9.9.9#dns.quad9.net"
        "149.112.112.112#dns.quad9.net"
        "2620:fe::fe#dns.quad9.net"
      ];
      Domains = [ "~." ];
      DNSOverTLS = true;
      DNSSEC = false;
      MulticastDNS = false; # no local-name chatter
      LLMNR = false;
    };
  };

  # ── Firewall ─────────────────────────────────────────────────────────────────
  networking.nftables.enable = true;
  networking.firewall = {
    enable = true;
    allowedTCPPorts = [ ]; # nothing listens for the LAN
    allowedUDPPorts = [ ];
    logRefusedConnections = true;
    # Reverse-path filtering: "loose" (the current default).
    checkReversePath = "loose";
  };
}
