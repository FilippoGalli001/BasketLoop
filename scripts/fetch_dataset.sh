#!/usr/bin/env bash
# Fetch the official CrunchCo contest CSVs from a pinned commit of isc-chlangle/sc-developer-contest-setup.
# Keeping the 4.5 MB CSVs out of this repository keeps git history and IPM packages small.
# Idempotent: does nothing if BOM.csv and products.csv are already present in the target directory.
set -euo pipefail

COMMIT="90f15b90705043aab2cd79092db925acc3604a62"
URL="https://github.com/isc-chlangle/sc-developer-contest-setup/archive/${COMMIT}.tar.gz"
DEST="${1:-data/crunchco}"

if [ -f "$DEST/products.csv" ] && [ -f "$DEST/BOM.csv" ]; then
  echo "Dataset already present in $DEST ($(ls -1 "$DEST"/*.csv | wc -l) CSV files)"
  exit 0
fi

mkdir -p "$DEST"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Fetching CrunchCo dataset (commit ${COMMIT:0:12}) -> $DEST"
if command -v curl >/dev/null 2>&1; then
  curl -fsSL "$URL" -o "$TMP/dataset.tar.gz"
elif command -v wget >/dev/null 2>&1; then
  wget -qO "$TMP/dataset.tar.gz" "$URL"
else
  echo "ERROR: neither curl nor wget is available" >&2
  exit 1
fi

tar -xzf "$TMP/dataset.tar.gz" -C "$TMP"
SRC="$TMP/sc-developer-contest-setup-${COMMIT}/dataset"
cp "$SRC"/*.csv "$DEST"/

COUNT="$(ls -1 "$DEST"/*.csv | wc -l)"
if [ ! -f "$DEST/products.csv" ] || [ ! -f "$DEST/BOM.csv" ] || [ "$COUNT" -lt 17 ]; then
  echo "ERROR: expected 17 CSV files including products.csv and BOM.csv, found $COUNT" >&2
  exit 1
fi
echo "Dataset ready in $DEST ($COUNT CSV files)"
