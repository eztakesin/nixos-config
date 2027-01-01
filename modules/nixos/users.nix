# Accounts: the operator plus a second, ordinary local account.
# Fully declarative (`mutableUsers = false`): password hashes come from sops (secrets/users.yaml,
# see https://nixos.ssf.network/runbook/secrets/). Without that file the accounts have no password and cannot log in — prepare the
# hashes before the first install. Root is locked; privilege goes through sudo-rs (hardening/permissions.nix).
# Homes are 0700 and live on the persistent @home subvolume.
{
  config,
  lib,
  pkgs,
  my,
  ...
}:
let
  userSecrets = ../../secrets/users.yaml;
  haveUserSecrets = builtins.pathExists userSecrets;
  # With my.features.homed the operator account is owned by systemd-homed (modules/nixos/homed.nix).
  homed = (my.features or { }).homed or false;
  # my.hostKey = false: no key on the machine (secrets.nix), so no sops here. The hashes are then files that
  # only root can read, one per account, on the encrypted disk; they never leave the machine. Set or change one:
  #   sudo -v; mkpasswd -m yescrypt | sudo sh -c 'umask 077; cat >/persist/var/lib/passwords/NAME'
  # and switch to the configuration again.
  hostKey = my.hostKey or true;
  passwords = "/persist/var/lib/passwords";
in
{
  users.mutableUsers = false;
  # Until secrets/users.yaml exists no account has a password. Say so explicitly (and warn) instead of
  # failing evaluation; the installer flow creates the hashes first (https://nixos.ssf.network/runbook/secrets/).
  # Also true under homed: the only admin is then the homed operator, invisible to this check.
  users.allowNoPasswordLogin = (hostKey && !haveUserSecrets) || homed;
  warnings = lib.optional (hostKey && !haveUserSecrets) "secrets/users.yaml is missing: no account has a password yet. Create it per https://nixos.ssf.network/runbook/secrets/ before installing.";

  users.users.${my.user.username} =
    if homed then
      {
        # A disabled stub: the account itself comes from systemd-homed. Home-Manager reads the name and
        # home directory from here and still builds the profile (nixpkgs config/users-groups.nix).
        enable = false;
        isNormalUser = true;
      }
    else
      {
        isNormalUser = true;
        description = my.user.fullName;
        extraGroups = [
          "wheel"
          "networkmanager"
          "video"
          "audio"
        ];
        shell = pkgs.fish;
        homeMode = "0700";
        hashedPasswordFile =
          if hostKey then
            lib.mkIf haveUserSecrets config.sops.secrets."password-operator".path
          else
            "${passwords}/${my.user.username}";
      };

  users.users.${my.secondary.username} = {
    isNormalUser = true;
    description = my.secondary.fullName;
    extraGroups = [ "networkmanager" ]; # no wheel
    shell = pkgs.bash;
    homeMode = "0700";
    hashedPasswordFile =
      if hostKey then
        lib.mkIf haveUserSecrets config.sops.secrets."password-secondary".path
      else
        "${passwords}/${my.secondary.username}";
  };

  # NixOS only warns when such a file is missing, and locks the account. So: no switch without them. The list
  # is a file of the system being switched to ($1).
  environment.etc."cobalt/password-files" = lib.mkIf (!hostKey) {
    text = lib.concatMapStrings (name: "${passwords}/${name}\n") (
      lib.optional (!homed) my.user.username ++ [ my.secondary.username ]
    );
  };
  system.preSwitchChecks.cobaltPasswordFiles = lib.mkIf (!hostKey) ''
    while IFS= read -r file; do
      first=""
      if [ -r "$file" ]; then
        IFS= read -r first < "$file" || true
      fi
      case "$first" in
        '$'*) ;;
        *)
          echo "cobalt: there is no password hash in $file: nobody could log in to that account after this switch." >&2
          echo "cobalt: set it first (the command is in modules/nixos/users.nix), or take hostKey = false out again." >&2
          exit 1
          ;;
      esac
    done < "''${1:-}/etc/cobalt/password-files"
  '';

  users.users.root.hashedPassword = "!"; # locked

  programs.fish.enable = true;

  sops.secrets = lib.mkIf (hostKey && haveUserSecrets) {
    "password-operator" = lib.mkIf (!homed) {
      sopsFile = userSecrets;
      neededForUsers = true;
    };
    "password-secondary" = {
      sopsFile = userSecrets;
      neededForUsers = true;
    };
  };
}
