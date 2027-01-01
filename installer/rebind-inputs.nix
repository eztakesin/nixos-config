# What the installer image must carry so that scripts/install.sh can rebuild the system OFFLINE for a
# buyer's own settings.
#
# In its OFFLINE-REBIND mode install.sh writes my/private.nix (disks, names, locale, time zone, scale) and
# runs `nix build --offline` of the system. Nix then builds every derivation whose result differs from the
# embedded system's, and for each of them it needs the outputs of all its inputs. Many of those inputs are
# used only while building: the pieces an initrd is assembled from, the program that merges packages into
# one tree, a converter for shell variables. They are in no system's runtime closure, so an image that
# carries just the embedded system cannot rebuild anything. The first rehearsal in a virtual machine
# (2026-12-31) wanted to build 826 derivations, down to the compiler, and stopped at the first download.
#
# What is missing follows from the two build graphs:
#   embedded  derivations the image is built from; their outputs are in the image,
#   probes    the same system evaluated for different settings (flake.nix, mkRebindProbe).
# A derivation of a probe that is not in the embedded graph has to be built at install time ("specific").
# Every input of a specific derivation that is in the embedded graph is something the image must carry,
# and so is every source file a specific derivation reads.
#
# The graphs are in the .drv files. Pure evaluation may not read those, so a small build does
# (./rebind-inputs.py, which sees only the .drv files: nothing of either system is built for it), and its
# answer is read back here. That is an import from a derivation: evaluating an installer image builds this
# one derivation first.
#
# Result: a text file naming the outputs and the source files. Listing it in isoImage.storeContents puts
# them, and what they need at run time, into the image. Outside Nix, check-offline-rebind.py (kept with the
# rehearsal tools) answers the same question for a tree made the way install.sh makes it.
{
  lib,
  runCommand,
  writeText,
  python3,
  embedded,
  probes,
}: let
  # The .drv file itself as a build input, without the outputs it describes.
  drvFile = d: builtins.unsafeDiscardOutputDependency d.drvPath;
  answer = runCommand "cobalt-rebind-inputs.json" {nativeBuildInputs = [python3];} ''
    python3 ${./rebind-inputs.py} \
      ${lib.concatMapStringsSep "," drvFile embedded} \
      ${lib.concatMapStringsSep "," drvFile probes} > $out
  '';
  found = builtins.fromJSON (builtins.unsafeDiscardStringContext (builtins.readFile answer));

  output = o: builtins.appendContext o.path {${o.drv} = {outputs = [o.output];};};
  source = p: builtins.appendContext p {${p} = {path = true;};};
in
  writeText "cobalt-rebind-inputs" (lib.concatLines (map output found.outputs ++ map source found.sources))
