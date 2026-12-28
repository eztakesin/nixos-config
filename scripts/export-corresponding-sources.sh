#!/usr/bin/env bash
# export-corresponding-sources.sh — Export ALL fixed-output upstream source derivations
# (both single-file `flat` archives/patches AND directory `recursive` checkouts/vendor trees)
# in the build graph of a distributable image (`images.installer-dist` or `images.installer-dist-cn`),
# measure total uncompressed and compressed byte sizes, and write a joint checksum manifest
# pairing the binary artifact with its exact corresponding source archive for S.S.F YubiKey signing.
#
# Usage:
#   ./scripts/export-corresponding-sources.sh [flake-output] [out-dir] [built-image-path]
# Example:
#   ./scripts/export-corresponding-sources.sh .#images.installer-dist ./dist-release ./result/iso/cobalt-installer.iso
set -euo pipefail

TARGET="${1:-.#images.installer-dist}"
OUT_DIR="${2:-./dist-sources}"
IMAGE_PATH="${3:-}"
MEASURE_ONLY="${COBALT_MEASURE_ONLY:-0}"

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

echo "== 1. Resolving derivation graph for $TARGET =="
ROOT_DRV="$(nix eval --raw "${TARGET}.drvPath")"
echo "Root drv: $ROOT_DRV"

MANIFEST="$OUT_DIR/SOURCES-MANIFEST.tsv"
FOD_DRVS="$OUT_DIR/fod-drvs.txt"

# Query all .drv requisites and select EVERY fixed-output derivation (`outputHash` present in outputs/env),
# capturing BOTH `flat` (single-file tarballs/patches) and `recursive` (directory/VCS checkouts).
# Exclude NixOS VM/ISO image builders if any declare outputHash? Standard nixpkgs image builders do NOT declare outputHash.
nix-store -q --requisites "$ROOT_DRV" | grep '\.drv$' > "$OUT_DIR/all-drvs.txt"

python3 - "$OUT_DIR/all-drvs.txt" "$FOD_DRVS" "$MANIFEST" <<'PY'
import json, pathlib, subprocess, sys

all_drvs_path, fod_drvs_path, manifest_path = map(pathlib.Path, sys.argv[1:4])
drvs = [line.strip() for line in all_drvs_path.read_text().splitlines() if line.strip()]

# Batch `nix derivation show` in chunks to avoid ARG_MAX limits
fods = []
CHUNK = 400
for i in range(0, len(drvs), CHUNK):
    chunk = drvs[i:i + CHUNK]
    raw = subprocess.check_output(["nix", "derivation", "show", *chunk], text=True)
    data = json.loads(raw)
    derivs = data["derivations"] if isinstance(data.get("derivations"), dict) else data
    for drv_key, info in derivs.items():
        if not isinstance(info, dict):
            continue
        drv_path = drv_key if drv_key.startswith("/nix/store/") else f"/nix/store/{drv_key}"
        env = info.get("env", {})
        outputs = info.get("outputs", {})
        out_info = outputs.get("out", {})
        hash_obj = out_info.get("hash") if isinstance(out_info.get("hash"), dict) else {}
        h_algo = hash_obj.get("algo") or out_info.get("hashAlgo") or env.get("outputHashAlgo") or ""
        h_val = hash_obj.get("digest") or (out_info.get("hash") if isinstance(out_info.get("hash"), str) else "") or env.get("outputHash") or ""
        if not h_val:
            continue
        mode = hash_obj.get("method") or out_info.get("method") or env.get("outputHashMode") or "flat"
        out_path = out_info.get("path") or env.get("out") or ""
        if out_path and not out_path.startswith("/nix/store/"):
            out_path = f"/nix/store/{out_path}"
        name = info.get("name") or env.get("name") or pathlib.Path(out_path).name
        urls = env.get("urls") or env.get("url") or ""
        fods.append((drv_path, out_path, name, mode, h_algo, h_val, urls))

fods.sort(key=lambda r: r[1])
flat_count = sum(1 for r in fods if r[3] in ("flat", "text"))
rec_count = sum(1 for r in fods if r[3] not in ("flat", "text"))

fod_drvs_path.write_text("\n".join(r[0] for r in fods) + "\n", encoding="utf-8")
with manifest_path.open("w", encoding="utf-8") as f:
    f.write("store_path\tname\tmode\thash_algo\thash\turls\n")
    for _, out_path, name, mode, h_algo, h_val, urls in fods:
        f.write(f"{out_path}\t{name}\t{mode}\t{h_algo}\t{h_val}\t{urls}\n")

print(f"Total derivations in graph: {len(drvs)}")
print(f"Total fixed-output source derivations: {len(fods)} (single-file/flat: {flat_count}, directory/recursive: {rec_count})")
PY

if [ "$MEASURE_ONLY" = "1" ]; then
  echo "COBALT_MEASURE_ONLY=1 set; manifest written to $MANIFEST without realising missing source tarballs."
  exit 0
fi

echo "== 2. Realising all fixed-output source derivations into /nix/store =="
xargs -n 100 nix-store --realise < "$FOD_DRVS" >/dev/null

echo "== 3. Measuring exact uncompressed byte volume =="
STORE_PATHS="$OUT_DIR/fod-store-paths.txt"
tail -n +2 "$MANIFEST" | cut -f1 > "$STORE_PATHS"

TOTAL_BYTES=$(python3 - "$STORE_PATHS" <<'PY'
import os, pathlib, sys
total = 0
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    p = line.strip()
    if not p or not os.path.exists(p):
        continue
    if os.path.islink(p) or os.path.isfile(p):
        total += os.lstat(p).st_size
    else:
        for root, dirs, files in os.walk(p, followlinks=False):
            for name in files:
                fp = os.path.join(root, name)
                total += os.lstat(fp).st_size
print(total)
PY
)
echo "Total uncompressed corresponding-source bytes: $TOTAL_BYTES ($(awk "BEGIN {printf \"%.2f GiB\", $TOTAL_BYTES/1073741824}"))"

COMMIT_REV="$(git rev-parse --short=12 HEAD 2>/dev/null || echo "dirty")"
ARCHIVE_NAME="cobalt-corresponding-sources-${COMMIT_REV}.tar.zst"
ARCHIVE_PATH="$OUT_DIR/$ARCHIVE_NAME"

echo "== 4. Packing deterministic archive: $ARCHIVE_PATH =="
tar --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner \
  -cf - "$MANIFEST" -T "$STORE_PATHS" | zstd -T0 -10 -o "$ARCHIVE_PATH"

ARCHIVE_BYTES="$(wc -c < "$ARCHIVE_PATH" | tr -d ' ')"
echo "Compressed archive bytes: $ARCHIVE_BYTES ($(awk "BEGIN {printf \"%.2f GiB\", $ARCHIVE_BYTES/1073741824}"))"

echo "== 5. Writing joint release SHA256SUMS (binds image + corresponding source archive together) =="
SUMS="$OUT_DIR/SHA256SUMS"
{
  echo "# cobalt release manifest — commit: $(git rev-parse HEAD 2>/dev/null || echo unknown)"
  echo "# flake.lock sha256: $(shasum -a 256 flake.lock | awk '{print $1}')"
  if [ -n "$IMAGE_PATH" ] && [ -f "$IMAGE_PATH" ]; then
    (cd "$(dirname "$IMAGE_PATH")" && shasum -a 256 "$(basename "$IMAGE_PATH")")
  fi
  (cd "$OUT_DIR" && shasum -a 256 "$ARCHIVE_NAME" "$(basename "$MANIFEST")")
} > "$SUMS"
cat "$SUMS"

cat <<EOF

Next (owner hardware key signing step):
  gpg --armor --detach-sign --output "$SUMS.asc" "$SUMS"
  gpg --verify "$SUMS.asc" "$SUMS"
EOF
