# Temporary backports from nixpkgs master (see the header of each package.nix). Each attribute falls back to
# the pinned nixpkgs as soon as that ships the same or a newer fcitx5-mozc, so the overlay can be left in place
# until it is deleted. The condition sits inside the attributes: an overlay whose attribute *names* depend on
# `prev` would recurse infinitely.
final: prev:
let
  stale = prev.lib.versionOlder prev.fcitx5-mozc.version "3.35";
in
{
  merge-ut-dictionaries = if stale then final.callPackage ./merge-ut-dictionaries/package.nix { } else prev.merge-ut-dictionaries;
  mozc = if stale then final.callPackage ./mozc/package.nix { } else prev.mozc;
  fcitx5-mozc = if stale then final.callPackage ./fcitx5-mozc/package.nix { } else prev.fcitx5-mozc;
  # cargo-llvm-cov 0.9.0 is not in the binary cache on this nixpkgs: its test suite fails in the sandbox
  # (`cargo test` of the fixtures), so the package is built here with the tests skipped. Guarded by the
  # version so the override stops applying once nixpkgs ships a newer, cached build.
  cargo-llvm-cov =
    if prev.cargo-llvm-cov.version == "0.9.0" then prev.cargo-llvm-cov.overrideAttrs (_: { doCheck = false; }) else prev.cargo-llvm-cov;
  # contrast 0.0.11 does not compile with the Rust of this nixpkgs (1.100), so it is not in the binary cache
  # and its build here fails: the ashpd 0.9.1 it vendors leaves the return type of one D-Bus call to
  # inference, and Rust no longer falls back to `()` there (rust-lang/rust#148922). Name the type at that
  # one call. Guarded twice so that it gets out of the way by itself: by the version, and by the line still
  # being there (a nixpkgs that fixes it under the same version is then left alone).
  contrast =
    if prev.contrast.version == "0.0.11" then
      prev.contrast.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          ashpdClipboard="''${cargoDepsCopy:-$NIX_BUILD_TOP/contrast-0.0.11-vendor}/source-registry-0/ashpd-0.9.1/src/desktop/clipboard.rs"
          if [ -f "$ashpdClipboard" ] && grep -qF 'self.0.call("SetSelection", &(session, options)).await?;' "$ashpdClipboard"; then
            substituteInPlace "$ashpdClipboard" \
              --replace-fail 'self.0.call("SetSelection", &(session, options)).await?;' \
                             'self.0.call::<()>("SetSelection", &(session, options)).await?;'
          else
            echo "contrast backport: the ashpd line is not there any more, nothing patched"
          fi
        '';
      })
    else
      prev.contrast;
  # fedistar 1.13.3: the same change in Rust's inference, in the wl-clipboard-rs 0.8.1 it vendors
  # (`Result<_, _>` collected from `Result<(), _>` items). Same two guards.
  fedistar =
    if prev.fedistar.version == "1.13.3" then
      prev.fedistar.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          wlClipboardCopy="''${cargoDepsCopy:-$NIX_BUILD_TOP/fedistar-1.13.3-vendor}/source-registry-0/wl-clipboard-rs-0.8.1/src/copy.rs"
          if [ -f "$wlClipboardCopy" ] && grep -qF 'let result: Result<_, _> = results.into_iter().collect();' "$wlClipboardCopy"; then
            substituteInPlace "$wlClipboardCopy" \
              --replace-fail 'let result: Result<_, _> = results.into_iter().collect();' \
                             'let result: Result<(), _> = results.into_iter().collect();'
          else
            echo "fedistar backport: the wl-clipboard-rs line is not there any more, nothing patched"
          fi
        '';
      })
    else
      prev.fedistar;
}
