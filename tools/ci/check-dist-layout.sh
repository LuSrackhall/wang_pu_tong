#!/usr/bin/env bash
# Verifies that a dist directory containing subdirectories can be normalized
# into flat release files and checksummed without "Is a directory" failures.
set -euo pipefail

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT

dist="$workdir/dist"
mkdir -p "$dist/data/assets"
printf 'binary payload\n' > "$dist/app.bin"
printf 'nested asset\n' > "$dist/data/assets/asset.dat"
printf 'readme\n' > "$dist/README.txt"

shopt -s nullglob
for dir in "$dist"/*/; do
  name="$(basename "$dir")"
  tar -C "$dir" -czf "$dist/${name}.tar.gz" .
  rm -rf "$dir"
done

for entry in "$dist"/*; do
  if [ -d "$entry" ]; then
    echo "FAIL: dist still contains a directory: $entry" >&2
    exit 1
  fi
done

if [ ! -f "$dist/data.tar.gz" ]; then
  echo "FAIL: data directory was not packed into data.tar.gz" >&2
  exit 1
fi

checksums="$(
  cd "$dist"
  rm -f SHA256SUMS
  find . -type f ! -name 'SHA256SUMS' -print0 |
    sort -z |
    xargs -0 -r sha256sum > SHA256SUMS
  cat SHA256SUMS
)"
printf '%s\n' "$checksums"

if printf '%s' "$checksums" | grep -q 'Is a directory'; then
  echo "FAIL: checksum step encountered a directory" >&2
  exit 1
fi

(
  cd "$dist"
  sha256sum --ignore-missing -c SHA256SUMS
)

echo "OK: dist layout normalized; checksums verified"
