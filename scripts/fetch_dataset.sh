#!/usr/bin/env bash
# Fetch the official CrunchCo contest CSVs from a pinned commit of isc-chlangle/sc-developer-contest-setup, and check
# every file against data/crunchco.sha256 (versioned). Keeping the 4.5 MB CSVs out of this repository keeps git history
# and IPM packages small. If the files are already there, only checks them.
set -euo pipefail

COMMIT="90f15b90705043aab2cd79092db925acc3604a62"
URL="https://github.com/isc-chlangle/sc-developer-contest-setup/archive/${COMMIT}.tar.gz"
DEST="${1:-data/crunchco}"
MANIFEST="$(cd "$(dirname "$0")/.." && pwd)/data/crunchco.sha256"

check() {
  if command -v sha256sum >/dev/null 2>&1; then (cd "$DEST" && sha256sum -c --quiet "$MANIFEST")
  else (cd "$DEST" && shasum -a 256 -c --quiet "$MANIFEST"); fi
}

[ -f "$MANIFEST" ] || { echo "ERROR: $MANIFEST not found" >&2; exit 1; }
FILES=$(wc -l < "$MANIFEST" | tr -d ' ')

if [ -f "$DEST/products.csv" ] && [ -f "$DEST/BOM.csv" ]; then
  check || { echo "ERROR: the CSVs in $DEST do not match $MANIFEST" >&2; exit 1; }
  echo "Dataset already present in $DEST ($FILES files checked)"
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
cp "$TMP/sc-developer-contest-setup-${COMMIT}/dataset/"*.csv "$DEST"/
check || { echo "ERROR: the downloaded CSVs do not match $MANIFEST" >&2; exit 1; }
echo "Dataset ready in $DEST ($FILES files checked)"
