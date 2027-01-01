# The text consoles (Ctrl+Alt+F3 and up): kmscon instead of the kernel's own terminal.
#
# The kernel's console draws from a font of at most 512 glyphs, so Chinese and Japanese come out as a row of
# boxes there: the shell's greeting, translated error messages, file names. kmscon draws with the system's
# fonts: Latin letters in Hack (which its NixOS module adds), and what Hack lacks in the CJK fonts of
# locale-fonts.nix. Seen in a virtual machine with Simplified and Traditional Chinese and Japanese.
#
# Always on, not only for CJK locales: a package that depends on my.locale would be missing from the installer
# image when it rebuilds the system offline for another language (installer/rebind-inputs.nix).
{ lib, ... }:
{
  services.kmscon.enable = true;

  # A way in must be left when kmscon cannot start (no usable display driver, a broken update). Its unit says
  # OnFailure=getty@%i.service, but the NixOS module takes getty@ out of the system altogether, because both
  # claim the name autovt@ (what logind starts on a switch to a free console). So: keep getty@ and take only
  # the name away from it. Nothing else is suppressed in this configuration, hence the plain mkForce.
  systemd.suppressedSystemUnits = lib.mkForce [ ];
  systemd.services."getty@".aliases = lib.mkForce [ ];

  # On that fallback the boxes would be back: speak English there.
  programs.fish.loginShellInit = ''
    if test "$TERM" = linux
        switch "$LANG"
            case 'zh*' 'ja*' 'ko*'
                set -gx LC_ALL C.UTF-8
        end
    end
  '';
  programs.bash.loginShellInit = ''
    if [ "$TERM" = linux ]; then
      case "$LANG" in
        zh* | ja* | ko*) export LC_ALL=C.UTF-8 ;;
      esac
    fi
  '';
}
