# sops-nix wiring. Secrets are committed as sops ciphertext under secrets/ and decrypted at activation
# into /run/secrets (tmpfs, root:root 0400 by default). Plaintext never enters the Nix store.
#
# Under systemd stage-1 the activation script (including sops' setupSecrets) runs inside the initrd, so
# the host's age key has to live on a filesystem that is mounted there → /persist (sops-nix README).
# Key lifecycle: https://nixos.ssf.network/runbook/secrets/ (generate on the workstation, add the public key to .sops.yaml).
#
# That file is a key in clear, on the encrypted disk. With my.hostKey = false there is none, and nothing is
# decrypted at boot: the password hashes are files that only root can read (users.nix), and whatever else is
# secret is opened after login, by a person, with a YubiKey (PIN and touch). A YubiKey cannot simply take the
# file's place: at the moment of this decryption there is no smart-card service and nobody to ask for a PIN.
{ lib, my, ... }:
{
  sops = lib.mkIf (my.hostKey or true) {
    age.keyFile = "/persist/var/lib/sops-nix/key.txt";
    age.generateKey = false; # generated deliberately, not on first boot (its public key must be a recipient)
    age.sshKeyPaths = [ ];
    gnupg.sshKeyPaths = [ ];
  };
}
