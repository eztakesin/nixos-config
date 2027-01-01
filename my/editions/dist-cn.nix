# Mainland China redistributable edition (`cobalt-dist-cn` / `images.installer-dist-cn`).
# The standard redistributable edition minus everything that exists only in the global edition: the
# programs named in `../global.nix` and the modules that flake.nix leaves out of the Mainland source tree.
# Deliberately ignores `../private.nix`.
let
  dist = import ./dist.nix;
  global =
    if builtins.pathExists ../global.nix
    then import ../global.nix
    else {
      dock = {
        browsers = [];
        messengers = [];
      };
    };
  globalOnlyDock = global.dock.browsers ++ global.dock.messengers;
in
  removeAttrs dist (builtins.attrNames (global.settings or {}))
  // {
    features =
      dist.features
      // {
        mainland = true;
      };
    desktop =
      dist.desktop
      // {
        dock = builtins.filter (e: !(builtins.elem e globalOnlyDock)) dist.desktop.dock;
        dockOptional = [];
      };
  }
