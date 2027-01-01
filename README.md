<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/logo-dark.svg">
    <img src=".github/logo-light.svg" width="140" alt="The NixOS snowflake in the colours of the transgender flag">
  </picture>
</p>

<h1 align="center">cobalt</h1>

<p align="center">A hardened, privacy-first NixOS laptop configuration.<br>
<strong>Documentation in six languages: <a href="https://nixos.ssf.network">nixos.ssf.network</a></strong></p>

cobalt is the NixOS configuration of a laptop used for sensitive work. It is built so that a lost or seized
laptop gives nothing away, so that tampering does not go unnoticed, and so that the whole system can be
audited and rebuilt from one declarative source. Every protection also states what it does *not* do.

<p align="center"><img src=".github/diagrams/layers.svg" width="820" alt="The protection layers, from the outside in: network, applications, system hardening, boot integrity, unlocking, disk encryption, and the data at the centre; pinned software and the reset on every boot stand beside the stack"></p>

## How it fits together

- **The disk is encrypted end to end**, and the information needed to unlock it lives on a separate USB
  **key stick**: without the stick the laptop does not even start. Unlocking takes a **YubiKey** (PIN and
  touch); a passphrase and a recovery key are the fallbacks. [Disk encryption and boot →](https://nixos.ssf.network/architecture/disk-and-boot/)
- **Secure Boot** with the laptop's own keys refuses modified boot files.
- **The system part of the disk is reset at every boot**; only an explicit list of things survives.
  [A fresh system on every boot →](https://nixos.ssf.network/architecture/ephemeral-system/)
- **Network:** a default-deny firewall, an encrypted proxy, encrypted DNS, a Wi-Fi address that changes from
  network to network, and Tor. [Network →](https://nixos.ssf.network/architecture/network/)
- **Sandboxes:** browsers and the document viewer in bubblewrap, messengers in Flatpak, AppArmor profiles.
  [Applications →](https://nixos.ssf.network/architecture/applications/)
- **Desktop:** KDE Plasma with the Itchy theme and tiling after i3 and dwm, a login screen that names no accounts,
  and input methods for Chinese, Japanese and the European languages. [Desktop and input methods →](https://nixos.ssf.network/architecture/desktop/)
- **Every key, password and PIN** is documented with what it opens, where it lives and where it is weak.
  [Keys and secrets →](https://nixos.ssf.network/architecture/keys/)

<p align="center"><img src=".github/diagrams/disk-layout.svg" width="820" alt="The key stick with its boot files, disk header, rescue system and exchange area beside the internal disk, one encrypted area without a partition table"></p>

## Installing

<p align="center"><img src=".github/diagrams/install-flow.svg" width="820" alt="The installation in five rows: prepare on the workstation, set up the laptop firmware, run the installer (host key, device ids, disko, passphrase, YubiKey, recovery key, system copy, rescue system), then the first boot with Secure Boot"></p>

The installer image is built from the final configuration and installs offline; the host key is the one thing
typed in by hand. Every step of the [install runbook](https://nixos.ssf.network/runbook/install/) says what you
type, why, and what it protects against. After that, the [day-to-day runbook](https://nixos.ssf.network/runbook/operations/)
covers changing the configuration (one `nixos-rebuild`, signing included), the header backup and the spare stick.

**Status:** builds, installs in a QEMU rehearsal of the real procedure, and was installed on the laptop on
2026-10-25 (offline install, first boot to the desktop); Secure Boot is on with the laptop's own
keys (`enabled (user)`). The [status page](https://nixos.ssf.network/architecture/status/) lists what is finished, what is
planned and the known weaknesses.

## Personalising

Your own values go in `my/private.nix`, which git ignores: copy the commented template
[`my/example.private.nix`](my/example.private.nix) and change what you need. [`my/default.nix`](my/default.nix) merges it
over [`my/public.nix`](my/public.nix) key by key, so a few lines are enough. The public baseline defaults to a neutral
hostname (`cobalt`), the stable `linuxPackages_latest` kernel, the stock `breeze_cursors` pointer theme, and
`features.distributable = true` (no package that may not be redistributed; what nixpkgs marks unfree but
redistributable, in practice firmware and microcode, is admitted). For desktop tweaks, for example:

```nix
{
  desktop = {
    iconTheme = "Zafiro-icons-Dark";
    scale = 1.5;
    clock = { format = "12h"; seconds = false; lockScreen = "h:mm AP"; };
  };
}
```

The [personalisation page](https://nixos.ssf.network/reference/personalisation/) lists every desktop setting with
its default: theme, icons, cursor, wallpaper, display scale, clocks, formats, power, screen locking, session and
dock.

## Repository layout

| Path | Contents |
|---|---|
| `flake.nix` | inputs, the host factory, `cobalt` / `cobalt-dist` / `cobalt-dist-cn` and installer image outputs |
| `my/` | `my/public.nix` (redistributable defaults), `my/editions/` (`dist.nix`, `dist-cn.nix`), `my/default.nix` (merges git-ignored `my/private.nix`; template: `my/example.private.nix`), and `my/global.nix` (what only the global edition has, including the list of files left out of the Mainland edition's source tree) |
| `hosts/cobalt/` | the laptop: hardware support and the disk layout (disko) |
| `modules/nixos/` | the hardened module set: boot chain, impermanence, network, sandboxing, service hardening, users, desktop |
| `home/` | the operator's Home-Manager profile |
| `pkgs/` | bubblewrap sandbox wrappers for the browsers and the document viewer; the Itchy theme and the macOS cursor |
| `installer/` | the offline installer image, and the anonymous rescue system it writes to the key stick |
| `scripts/` | `flash-usb.sh` (macOS/Linux), `install.sh`, `vm-rehearsal.sh`, `sync-key-stick.sh` (the spare key stick; installed as a command) |
| `secrets/` | sops-encrypted secrets (template recipient config: `.sops.example.yaml`) |
| `example.CM.min.yaml` | skeleton of the mihomo profile that `secrets/mihomo.yaml` holds |

## Build

```sh
# evaluate only — works on any host with Nix (clean redistributable baseline)
nix eval --raw .#nixosConfigurations.cobalt-dist.config.system.build.toplevel.drvPath

# build the operator's own offline installer (reads git-ignored my/private.nix via `path:`)
nix build path:.#images.installer

# build the clean redistributable installer: its system is evaluated from a filtered copy of this
# tree that has no my/private.nix, no .sops.yaml and no secrets/
nix build .#images.installer-dist
```

On an installed machine the configuration is in `/persist/etc/cobalt/config`. Rebuild it with the `path:`
form, `sudo nixos-rebuild switch --flake path:/persist/etc/cobalt/config#cobalt`: a plain path is read as a
git flake as soon as the directory is a git repository, and a git flake does not see the git-ignored
`my/private.nix`. A configuration that still has the placeholder disks of `my/public.nix` refuses to be
switched to.

The logo is the "NixOS Logo" by Simon Frankau, Tim Cuthbertson, and Daniel Baker
([nixos/branding](https://github.com/NixOS/branding),
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)), recoloured with the transgender flag the way
[hyfetch](https://github.com/hykilpikonna/hyfetch) does.

## Support

<details>
<summary>Donate to the maintenance of this configuration</summary>

<br>

- A ⭐ on the repository helps too.
- Cryptocurrency: scan a code with your wallet, or copy the address from the box next to it. After pasting,
  compare the first and last six characters. The same addresses are listed at <https://play.ssf.network/donate>.
  For a private donation, use Monero or shielded Zcash; on the other networks the transfer is public.

<!-- donate:start (the data lives in .github/donate/; the documentation site and the store show the same addresses and QR codes, so change all of them together and compare them with addresses.json) -->


<img src=".github/donate/btc.svg" width="192" align="left" alt="QR code of the address for Bitcoin">

<img src=".github/donate/icon-btc.svg" width="24" height="24" align="top" alt=""> **Bitcoin**<br><sub>BTC, on the Bitcoin network</sub>

A Taproot address (it starts with bc1p). A few older wallets and exchanges cannot send to Taproot addresses yet.

```text
bc1pmuuq249apm4zs83kmgj2f444xjzdzu6amlc8j056h4mvx9l7wekqy2wgv6
```

<br clear="left">

<img src=".github/donate/evm.svg" width="184" align="left" alt="QR code of the address for Ethereum and EVM networks">

<img src=".github/donate/icon-evm.svg" width="24" height="24" align="top" alt=""> **Ethereum and EVM networks**<br><sub>ETH, stablecoins and other tokens on Ethereum, Base, Arbitrum, Optimism, Polygon, BNB Chain and other EVM networks</sub>

The same address on every EVM-compatible network: use whichever has the lowest fee for you.

```text
0x2f46f5b575c4ae379b58d4471b37d2ed55397f6d
```

<br clear="left">

<img src=".github/donate/sol.svg" width="184" align="left" alt="QR code of the address for Solana">

<img src=".github/donate/icon-sol.svg" width="24" height="24" align="top" alt=""> **Solana**<br><sub>SOL and SPL tokens such as USDC, on Solana</sub>

No memo or tag is needed. Capital and small letters are different characters in a Solana address, so copy it rather than typing it.

```text
2pZjiHjADu2P9qwxc58pkvRWngGqBn7vE3d9gncu34XJ
```

<br clear="left">

<img src=".github/donate/xmr.svg" width="224" align="left" alt="QR code of the address for Monero">

<img src=".github/donate/icon-xmr.svg" width="24" height="24" align="top" alt=""> **Monero**<br><sub>XMR, on the Monero network</sub>

A subaddress (it starts with 8). No payment ID is needed.

```text
85pC3mUAFWnTjYzkEWLS3VQBZdq7FEKSbbLmeiouBnsr5PKqhuenfXPBsMYt8C6da4DnrTJ3RdjksC44zZRE6YpvJaq5fcn
```

<br clear="left">

<img src=".github/donate/zec.svg" width="272" align="left" alt="QR code of the address for Zcash">

<img src=".github/donate/icon-zec.svg" width="24" height="24" align="top" alt=""> **Zcash**<br><sub>ZEC, shielded, on the Zcash network</sub>

A unified address (it starts with u1) with shielded receivers only, and no transparent one. Send from a wallet that supports unified addresses; an exchange that can only withdraw to transparent t-addresses cannot send here.

```text
u146gwwuvfh97ufw4l329ry5ld0amxy740xjgj90wkx3qjkwc2yd6dysm6khfmk5m4mlrhkz65kmqnwxw74lytukpuqp4ymvtevsrf5fnt6uwlw4wjuvaj2saux70pjhzjhxz88z23940qgpgvzpuf0qxnehcv30y8pzu522laevjywy28
```

<br clear="left">

<!-- donate:end -->

</details>

## License

The configuration in this repository is released under the [MIT License](LICENSE).

Material from other people keeps its own terms: see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). That file also says what an
image built from this repository contains and where its source code is.

The MIT License covers the code. It does not grant any right to the name
"cobalt", to this project's logo or to its merchandise artwork.

The NixOS name and logo are trademarks of the NixOS Foundation. This project is
not affiliated with or endorsed by the NixOS Foundation.
