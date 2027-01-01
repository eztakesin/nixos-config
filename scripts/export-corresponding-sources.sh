#!/usr/bin/env bash
# export-corresponding-sources.sh — collect the sources a release was built from into one archive,
# measure it, and write the SHA256SUMS that binds the archive to the release artifacts for signing.
#
# What goes into the archive, for the build graph of every target given:
#   - every fixed-output derivation: the upstream tarballs, patches and source checkouts that the
#     build downloaded (single files and directories alike);
#   - every source file the graph takes from the local store that is not a derivation: the patches
#     and builder scripts kept inside nixpkgs and inside this repository;
#   - the source trees of this flake's inputs (nixpkgs, home-manager, lanzaboote, …) as locked;
#   - the configuration tree the image carries (the edition's filtered copy of this repository).
# What it does NOT contain: source for packages that nixpkgs itself only repackages from an upstream
# binary. Those are listed in SOURCES-MANIFEST.tsv like everything else, as the binary that was
# fetched; where a licence asks for source of such a package it has to be obtained upstream.
#
# One edition per run. The Mainland edition has its own graph and gets its own archive and its own
# SHA256SUMS in its own directory; the script refuses to mix editions and refuses a Mainland archive
# that names a component the Mainland edition must not contain.
#
# Usage:
#   scripts/export-corresponding-sources.sh <out-dir> <flake-target>[,<flake-target>…] [artifact…]
#
#   COBALT_RELEASE_VERSION=2026.12.28   version used in the archive name (required)
#   COBALT_MEASURE_ONLY=1               write the manifest and counts, download and pack nothing
#   COBALT_SOURCES_ONLY=1               allow a run with no artifact (the SHA256SUMS then covers sources only)
#
# Example (global edition, then the Mainland edition, each into its own directory):
#   COBALT_RELEASE_VERSION=2026.12.28 scripts/export-corresponding-sources.sh ./dist-release/global \
#     .#images.installer-dist,.#images.installer-arm64-dist,.#packages.x86_64-linux.portable-linux-bwrap \
#     ./dist-release/global/cobalt-dist-2026.12.28-x86_64.iso \
#     ./dist-release/global/cobalt-arm64-dist-2026.12.28-aarch64.iso \
#     ./dist-release/global/portable-linux-bwrap-2026.12.28.tar.zst
#   COBALT_RELEASE_VERSION=2026.12.28 scripts/export-corresponding-sources.sh ./dist-release/cn \
#     .#images.installer-dist-cn ./dist-release/cn/cobalt-dist-cn-2026.12.28-x86_64.iso
#
# Needs GNU tar (the archive is written with --sort and --mtime so that two runs give the same
# bytes). On macOS: nix shell nixpkgs#gnutar -c bash scripts/export-corresponding-sources.sh …
set -euo pipefail

die() {
  echo "error: $*" >&2
  exit 1
}

[ $# -ge 2 ] || die "usage: $0 <out-dir> <flake-target>[,<flake-target>…] [artifact…]"
OUT_DIR="$1"
TARGETS_CSV="$2"
shift 2
ARTIFACT_PATHS=("$@")

RELEASE_VER="${COBALT_RELEASE_VERSION:-}"
[ -n "$RELEASE_VER" ] || die "set COBALT_RELEASE_VERSION (it names the archive)"
MEASURE_ONLY="${COBALT_MEASURE_ONLY:-0}"
SOURCES_ONLY="${COBALT_SOURCES_ONLY:-0}"
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

TAR="$(command -v gtar || command -v tar || true)"
if [ "$MEASURE_ONLY" != 1 ]; then
  [ -n "$TAR" ] && "$TAR" --version 2>/dev/null | grep -q 'GNU tar' \
    || die "GNU tar is required (found: ${TAR:-none}). Try: nix shell nixpkgs#gnutar -c bash $0 …"
  if [ "${#ARTIFACT_PATHS[@]}" -eq 0 ] && [ "$SOURCES_ONLY" != 1 ]; then
    die "no release artifact given; the SHA256SUMS would bind the sources to nothing (COBALT_SOURCES_ONLY=1 to allow)"
  fi
  for art in ${ARTIFACT_PATHS[@]+"${ARTIFACT_PATHS[@]}"}; do
    [ -f "$art" ] || die "release artifact not found: $art"
  done
fi

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

# ── 1. targets, edition, build graph ──────────────────────────────────────────────────────────
echo "== 1. Resolving the build graph of: $TARGETS_CSV =="
IFS=',' read -r -a TARGET_ARR <<< "$TARGETS_CSV"
EDITION=""
ALL_REQ="$OUT_DIR/.requisites.tmp"
: > "$ALL_REQ"
for tgt in "${TARGET_ARR[@]}"; do
  tgt="$(printf '%s' "$tgt" | tr -d ' ')"
  [ -n "$tgt" ] || continue
  case "$tgt" in
    *-cn | *-cn.*) this=cn ;;
    *) this=global ;;
  esac
  [ -z "$EDITION" ] || [ "$EDITION" = "$this" ] \
    || die "targets of both editions in one run; export the Mainland edition separately, into its own directory"
  EDITION="$this"
  root_drv="$(nix eval --raw "${tgt}.drvPath")"
  echo "  $tgt -> $root_drv"
  nix-store -q --requisites "$root_drv" >> "$ALL_REQ"
done
[ -n "$EDITION" ] || die "no target given"
echo "  edition: $EDITION"

LC_ALL=C sort -u "$ALL_REQ" > "$OUT_DIR/.requisites.sorted"
grep '\.drv$' "$OUT_DIR/.requisites.sorted" > "$OUT_DIR/all-drvs.txt" || true
# Requisites that are not derivations are source files taken from the store as they are.
grep -v '\.drv$' "$OUT_DIR/.requisites.sorted" > "$OUT_DIR/input-sources.txt" || true
rm -f "$ALL_REQ" "$OUT_DIR/.requisites.sorted"

# The configuration tree this edition's images carry, and the locked source trees of the flake inputs.
if [ "$EDITION" = cn ]; then
  CONFIG_TREE="$(nix eval --raw "$REPO_ROOT#nixosConfigurations.installer-dist-cn.config.environment.etc.\"cobalt/config\".source")"
else
  CONFIG_TREE="$(nix eval --raw "$REPO_ROOT#nixosConfigurations.installer-dist.config.environment.etc.\"cobalt/config\".source")"
fi
nix flake archive --json "$REPO_ROOT" > "$OUT_DIR/.flake-archive.json"

MANIFEST="$OUT_DIR/SOURCES-MANIFEST.tsv"
FOD_DRVS="$OUT_DIR/fod-drvs.txt"
STORE_PATHS="$OUT_DIR/source-store-paths.txt"

python3 - "$OUT_DIR/all-drvs.txt" "$OUT_DIR/input-sources.txt" "$OUT_DIR/.flake-archive.json" "$CONFIG_TREE" \
  "$FOD_DRVS" "$MANIFEST" "$STORE_PATHS" <<'PY'
import json, pathlib, subprocess, sys

drvs_p, inputs_p, flake_p, config_tree, fod_drvs_p, manifest_p, paths_p = sys.argv[1:8]
drvs = [l.strip() for l in pathlib.Path(drvs_p).read_text().splitlines() if l.strip()]
rows = {}  # store path -> (name, kind, hash_algo, hash, urls)
fod_drvs = []

def urls_of(info):
    env = info.get("env", {}) or {}
    sa = info.get("structuredAttrs", {}) or {}
    u = env.get("urls") or env.get("url") or sa.get("urls") or sa.get("url") or ""
    return " ".join(u) if isinstance(u, list) else str(u)

# Every fixed-output derivation: an output with a declared hash, single file or directory.
CHUNK = 400
for i in range(0, len(drvs), CHUNK):
    raw = subprocess.check_output(["nix", "derivation", "show", *drvs[i:i + CHUNK]], text=True)
    data = json.loads(raw)
    derivs = data["derivations"] if isinstance(data.get("derivations"), dict) else data
    for key, info in derivs.items():
        if not isinstance(info, dict):
            continue
        env = info.get("env", {}) or {}
        out = (info.get("outputs", {}) or {}).get("out", {}) or {}
        h = out.get("hash")
        hobj = h if isinstance(h, dict) else {}
        digest = hobj.get("digest") or (h if isinstance(h, str) else "") or env.get("outputHash") or ""
        if not digest:
            continue
        algo = hobj.get("algo") or out.get("hashAlgo") or env.get("outputHashAlgo") or ""
        mode = hobj.get("method") or out.get("method") or env.get("outputHashMode") or "flat"
        path = out.get("path") or env.get("out") or ""
        if path and not path.startswith("/nix/store/"):
            path = "/nix/store/" + path
        if not path or path in rows:
            continue
        name = info.get("name") or env.get("name") or pathlib.Path(path).name
        kind = "fetched-file" if mode in ("flat", "text") else "fetched-tree"
        rows[path] = (name, kind, algo, digest, urls_of(info))
        fod_drvs.append(key if key.startswith("/nix/store/") else "/nix/store/" + key)

fetched = len(rows)

# Source files taken from the store as they are (patches, builder scripts, local source trees).
for line in pathlib.Path(inputs_p).read_text().splitlines():
    p = line.strip()
    if p and p not in rows:
        rows[p] = (pathlib.Path(p).name.split("-", 1)[-1], "store-source", "", "", "")
taken = len(rows) - fetched

# The locked source trees of the flake's inputs (the flake's own tree is replaced by the edition's
# configuration tree: that is what the image carries).
def walk(node, name):
    for child, sub in (node.get("inputs") or {}).items():
        label = f"{name}/{child}" if name else child
        p = sub.get("path")
        if p and p not in rows:
            rows[p] = ("flake-input:" + label, "flake-input", "", "", "")
        walk(sub, label)
walk(json.loads(pathlib.Path(flake_p).read_text()), "")
rows[config_tree] = ("configuration-tree", "configuration", "", "", "")
flake_inputs = len(rows) - fetched - taken

ordered = sorted(rows.items())
pathlib.Path(fod_drvs_p).write_text("".join(d + "\n" for d in sorted(set(fod_drvs))), encoding="utf-8")
pathlib.Path(paths_p).write_text("".join(p + "\n" for p, _ in ordered), encoding="utf-8")
with open(manifest_p, "w", encoding="utf-8") as f:
    f.write("store_path\tname\tkind\thash_algo\thash\turls\n")
    for p, (name, kind, algo, digest, urls) in ordered:
        f.write(f"{p}\t{name}\t{kind}\t{algo}\t{digest}\t{urls}\n")

print(f"derivations in the graph: {len(drvs)}")
print(f"fetched sources (fixed-output): {fetched} "
      f"(files: {sum(1 for r in rows.values() if r[1] == 'fetched-file')}, trees: {sum(1 for r in rows.values() if r[1] == 'fetched-tree')})")
print(f"source files taken from the store: {taken}")
print(f"flake input trees + configuration tree: {flake_inputs}")
PY
rm -f "$OUT_DIR/.flake-archive.json"

# ── the Mainland archive must not name what the Mainland edition must not contain ──────────────
if [ "$EDITION" = cn ]; then
  FORBIDDEN='^(tor-[0-9]|tor-browser|torsocks|obfs4|snowflake-[0-9]|proton-?vpn|mihomo|metacubexd|clash|v2ray|xray|sing-box|shadowsocks|openvpn|openconnect|strongswan|vpnc|signal-desktop|telegram|element-desktop)'
  if tail -n +2 "$MANIFEST" | cut -f2 | grep -iE "$FORBIDDEN" > "$OUT_DIR/.forbidden.txt"; then
    echo "error: the Mainland source set names components that edition must not contain:" >&2
    sort -u "$OUT_DIR/.forbidden.txt" | head -30 >&2
    rm -f "$OUT_DIR/.forbidden.txt"
    exit 1
  fi
  rm -f "$OUT_DIR/.forbidden.txt"
  echo "  Mainland check: no forbidden component named in the manifest"
fi

if [ "$MEASURE_ONLY" = "1" ]; then
  echo "COBALT_MEASURE_ONLY=1: manifest written to $MANIFEST; nothing downloaded or packed."
  exit 0
fi

# ── 2. make every source present in the store ─────────────────────────────────────────────────
echo "== 2. Realising the fetched sources =="
xargs -n 100 nix-store --realise < "$FOD_DRVS" > /dev/null
while IFS= read -r p; do
  [ -e "$p" ] || die "source path is not in the store: $p"
done < "$STORE_PATHS"

# ── 3. measure ────────────────────────────────────────────────────────────────────────────────
echo "== 3. Measuring =="
TOTAL_BYTES=$(python3 - "$STORE_PATHS" <<'PY'
import os, pathlib, sys
total = 0
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    p = line.strip()
    if os.path.islink(p) or os.path.isfile(p):
        total += os.lstat(p).st_size
    else:
        for root, _dirs, files in os.walk(p, followlinks=False):
            for name in files:
                total += os.lstat(os.path.join(root, name)).st_size
print(total)
PY
)
echo "uncompressed: $TOTAL_BYTES bytes ($(awk "BEGIN {printf \"%.2f GiB\", $TOTAL_BYTES/1073741824}"))"

# ── 4. pack ───────────────────────────────────────────────────────────────────────────────────
if [ "$EDITION" = cn ]; then
  ARCHIVE_NAME="cobalt-corresponding-sources-cn-${RELEASE_VER}.tar.zst"
else
  ARCHIVE_NAME="cobalt-corresponding-sources-${RELEASE_VER}.tar.zst"
fi
ARCHIVE_PATH="$OUT_DIR/$ARCHIVE_NAME"
[ -f "$REPO_ROOT/THIRD-PARTY-NOTICES.md" ] && cp -f "$REPO_ROOT/THIRD-PARTY-NOTICES.md" "$OUT_DIR/THIRD-PARTY-NOTICES.md"

echo "== 4. Packing $ARCHIVE_PATH =="
# The manifest goes in by its bare name (-C), not by the path of this machine's output directory.
# Store paths are stored as nix/store/…; --hard-dereference keeps the bytes independent of whether
# the local store happens to be optimised.
"$TAR" --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner --hard-dereference \
  -cf - -C "$OUT_DIR" "$(basename "$MANIFEST")" -C / -T <(sed 's#^/##' "$STORE_PATHS") \
  | zstd -T0 -10 -q -o "$ARCHIVE_PATH" -f
ARCHIVE_BYTES="$(wc -c < "$ARCHIVE_PATH" | tr -d ' ')"
echo "compressed: $ARCHIVE_BYTES bytes ($(awk "BEGIN {printf \"%.2f GiB\", $ARCHIVE_BYTES/1073741824}"))"

# ── 5. checksums ──────────────────────────────────────────────────────────────────────────────
echo "== 5. Writing SHA256SUMS =="
SUMS="$OUT_DIR/SHA256SUMS"
COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
if [ -n "$(git -C "$REPO_ROOT" status --porcelain 2>/dev/null)" ]; then
  COMMIT="$COMMIT (working tree has uncommitted changes: NOT a release build)"
fi
{
  echo "# cobalt release $RELEASE_VER, edition: $EDITION"
  echo "# git commit: $COMMIT"
  echo "# flake.lock sha256: $(shasum -a 256 "$REPO_ROOT/flake.lock" | awk '{print $1}')"
  for art in ${ARTIFACT_PATHS[@]+"${ARTIFACT_PATHS[@]}"}; do
    (cd "$(dirname "$art")" && shasum -a 256 "$(basename "$art")")
  done
  (
    cd "$OUT_DIR"
    shasum -a 256 "$ARCHIVE_NAME" "$(basename "$MANIFEST")"
    [ -f THIRD-PARTY-NOTICES.md ] && shasum -a 256 THIRD-PARTY-NOTICES.md
  )
} > "$SUMS"
cat "$SUMS"

for art in ${ARTIFACT_PATHS[@]+"${ARTIFACT_PATHS[@]}"}; do
  [ "$(cd "$(dirname "$art")" && pwd)" = "$OUT_DIR" ] \
    || echo "note: $art is not in $OUT_DIR; r2-upload.fish sync-release publishes from one directory and checks every file named in SHA256SUMS"
done

cat <<EOF

Next (with the release signing key):
  gpg --armor --detach-sign --output "$ARCHIVE_PATH.asc" "$ARCHIVE_PATH"
  gpg --armor --detach-sign --output "$SUMS.asc" "$SUMS"
  gpg --verify "$ARCHIVE_PATH.asc" "$ARCHIVE_PATH"
  gpg --verify "$SUMS.asc" "$SUMS"
  fish site/scripts/r2-upload.fish sync-release "$OUT_DIR"
EOF
