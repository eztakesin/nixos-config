# Personal sops + age + YubiKey secret workflow for the operator account.
#
# CRITICAL SEPARATION OF CONCERNS:
#   - System secrets (modules/nixos/secrets.nix, repo root `.sops.yaml`) include
#     the unattended host age key (`/persist/var/lib/sops-nix/key.txt`, `&cobalt`)
#     so systemd stage-1 can decrypt boot-time secrets (user password hashes and what
#     system services need) into tmpfs `/run/secrets` without a YubiKey plugged in.
#   - Personal high-value secrets (recovery phrases, API keys, personal
#     tokens, recovery codes) MUST NEVER be encrypted to the host key `&cobalt`!
#     This module writes `~/secrets/.sops.yaml` using ONLY `my.sops.personalRecipients`
#     (YubiKey PIV age identity + offline paper backup), so decrypting any personal
#     secret requires the physical YubiKey (PIN + physical touch).
#
# MANDATORY YubiKey PIV policy when generating or rotating the YubiKey age identity:
#   age-plugin-yubikey --generate --slot <N> --pin-policy once --touch-policy always
# Never use `--touch-policy never`: ciphertexts in `~/secrets/` are readable by
# same-user processes, so physical touch on every decrypt is the security boundary.
#
# KEY ROTATION NOTE: `sops updatekeys` only re-wraps the existing data key for
# new recipients; it does NOT generate a new data key. After removing or replacing
# a compromised recipient, always run `sops rotate -i <file>` AND rotate the
# underlying secret values themselves if old ciphertexts could have been copied
# or committed to git history.
{
  config,
  lib,
  pkgs,
  my,
  ...
}: let
  ageKeyDir = "${config.home.homeDirectory}/.config/sops/age";
  secretsDir = "${config.home.homeDirectory}/secrets";
  recipients = (my.sops or {}).personalRecipients or [];
  haveRecipients = recipients != [];

  # Render ~/secrets/.sops.yaml as a single any-of key_group (YubiKey OR paper backup).
  # Never split into multiple key_groups (that creates an all-of threshold).
  personalSopsYaml = ''
    # Managed by Home-Manager (home/modules/sops.nix) — personal secrets ONLY.
    # Deliberately excludes the unattended host key (`cobalt`) in /persist/var/lib/sops-nix/key.txt.
    creation_rules:
      - path_regex: .*\.ya?ml$
        key_groups:
          - age:
    ${lib.concatMapStringsSep "\n" (r: "          - ${r}") recipients}
  '';
in {
  # sops with the YubiKey PIV age identity stub (`age-plugin-yubikey --identity`).
  # Deliberately NOT managed as a Nix store file so the YubiKey serial stays out of git/store.
  home.sessionVariables.SOPS_AGE_KEY_FILE = "${ageKeyDir}/keys.txt";

  home.activation.sopsPersonalDirs = lib.hm.dag.entryAfter ["writeBoundary"] ''
    mkdir -p "${ageKeyDir}" "${secretsDir}"
    chmod 700 "${ageKeyDir}" "${secretsDir}"
  '';

  home.file."secrets/.sops.yaml" = lib.mkIf haveRecipients {
    text = personalSopsYaml;
  };

  programs.fish.functions = {
    secret-save = {
      description = "encrypt a personal secret with sops (YubiKey + paper only) into ~/secrets/NAME.yaml";
      body = ''
        set -l name $argv[1]
        if test -z "$name"
            echo "usage: secret-save NAME" >&2
            return 1
        end
        if not test -f ~/secrets/.sops.yaml
            echo "missing ~/secrets/.sops.yaml: set my.sops.personalRecipients in my/private.nix" >&2
            return 1
        end
        read -s -P "$name> " value
        or return 1
        if test -z "$value"
            echo "empty input, aborting" >&2
            return 1
        end
        # Encode via JSON (`jq -Rs`) instead of raw `echo "$name: $value"` so values
        # containing `#`, `: `, leading quotes, or newlines are never corrupted or
        # truncated by YAML parsing. Use `${pkgs.jq}/bin/jq` explicitly to bypass
        # the `jq = "jaq"` shell alias.
        set -l tmp (mktemp)
        printf '%s' "$value" | ${pkgs.jq}/bin/jq -Rs --arg k "$name" '{($k): .}' \
          | sops --config ~/secrets/.sops.yaml -e --input-type json --output-type yaml \
            --filename-override ~/secrets/$name.yaml /dev/stdin > $tmp
        set -l st $pipestatus
        set -e value
        if test "$st[1]" -ne 0 -o "$st[2]" -ne 0 -o "$st[3]" -ne 0
            rm -f $tmp
            echo "secret-save failed (pipestatus: $st); ~/secrets/$name.yaml untouched" >&2
            return 1
        end
        chmod 600 $tmp
        mv $tmp ~/secrets/$name.yaml
        echo "saved: ~/secrets/$name.yaml (YubiKey/paper recipients only)"
      '';
    };

    secret-show = {
      description = "decrypt a personal sops secret from ~/secrets/NAME.yaml via YubiKey";
      body = ''
        set -l name $argv[1]
        if test -z "$name"
            echo "usage: secret-show NAME" >&2
            return 1
        end
        sops -d --input-type yaml --output-type yaml --extract "[\"$name\"]" ~/secrets/$name.yaml
      '';
    };

    secret-clip = {
      description = "decrypt a personal sops secret into Wayland clipboard (sensitive hint) and auto-clear after 30s";
      body = ''
        # LIMITATION: Even with `--sensitive` (wl-clipboard >= 2.3.0, sets the
        # `x-kde-passwordManagerHint` MIME type so Klipper skips history) and 30s
        # auto-clear, any clipboard watcher ignoring that hint, KDE Connect / sync
        # tools, or the focused Wayland window can still read the secret during the
        # window. Prefer `secret-show NAME | <cmd>` whenever stdin is supported.
        set -l name $argv[1]
        if test -z "$name"
            echo "usage: secret-clip NAME" >&2
            return 1
        end
        set -l val (secret-show $name | string collect)
        or return 1
        set -l expected_hash (printf '%s' "$val" | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -d' ' -f1)
        printf '%s' "$val" | ${pkgs.wl-clipboard}/bin/wl-copy --sensitive
        set -e val
        echo "copied '$name' to clipboard (--sensitive); auto-clearing in 30s if unchanged (note: clipboard managers ignoring password hints or sync tools may still capture it)" >&2
        ${pkgs.bash}/bin/sh -c 'sleep 30; cur=$(${pkgs.wl-clipboard}/bin/wl-paste --no-newline 2>/dev/null | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -d" " -f1); if [ "$cur" = "$1" ]; then ${pkgs.wl-clipboard}/bin/wl-copy --clear; fi' _ "$expected_hash" >/dev/null 2>&1 &
        disown
      '';
    };

    mnemonic-show = {
      description = "decrypt personal mnemonic from ~/secrets/mnemonic.yaml via YubiKey";
      body = ''
        secret-show mnemonic
      '';
    };
  };
}
