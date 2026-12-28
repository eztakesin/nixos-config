# Local evaluation entry point for `nixosConfigurations.cobalt`.
# Merges `my/public.nix` (the clean, redistributable MIT open-source baseline) with the git-ignored
# `my/private.nix` when evaluating via a path reference (`path:.#cobalt`).
#
# Distributable targets (`cobalt-dist` and `cobalt-dist-cn` in `flake.nix`) import `my/editions/dist*.nix`
# directly instead of this file so they NEVER read `my/private.nix`, even in a dirty working tree.
let
  public = import ./public.nix;
  private =
    if builtins.pathExists ./private.nix
    then import ./private.nix
    else {};
  merge = a: b:
    a
    // builtins.mapAttrs (
      k: v:
        if builtins.isAttrs v && builtins.isAttrs (a.${k} or null)
        then merge a.${k} v
        else v
    )
    b;
in
  merge public private
