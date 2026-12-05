#!/usr/bin/env bash
# Copies the EKV database directory to <dest>/ekv-<timestamp>. Stop the node first (or take a
# snapshot): the database is SQLite in WAL mode and a copy of a running node can be torn.
#
#   scripts/BACKUP.sh [data-dir] [dest-dir]
#
# Restore: put the copy at the EKV_DATA_DIR of another server and start it as the primary.
set -euo pipefail

SCRIPT_DIR=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
src="${1:-${EKV_DATA_DIR:-$SCRIPT_DIR/../data/ekv_store}}"
dest="${2:-$SCRIPT_DIR/../data/backups}"

[ -d "$src" ] || { echo "no database directory at $src" >&2; exit 1; }
out="$dest/ekv-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$dest"
cp -a "$src" "$out"
echo "Copied $src to $out"
