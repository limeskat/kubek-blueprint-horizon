#!/usr/bin/env bash
# Unpack a Horizon server archive into the official install layout:
#
#   releases/nightly/   the server, engine and preparer
#   current -> releases/nightly
#
# `horizon-server update` recognises that layout (releases/<tag> plus a
# `current` link) and can install Horizon's signed releases. Start the server
# with `./current/horizon-server run`.
#
# Usage: scripts/install-server.sh [horizon-server.tar.gz]
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$SERVER_DIR"

ARCHIVE="${1:-horizon-server.tar.gz}"

log() {
  printf '[horizon-install] %s\n' "$*"
}

die() {
  printf '[horizon-install] ERROR: %s\n' "$*" >&2
  exit 1
}

[ -f "$ARCHIVE" ] || die "Server archive not found: $ARCHIVE"

TMP_DIR="$(mktemp -d "$SERVER_DIR/.horizon-unpack.XXXXXXXX")" ||
  die "Could not create a temporary folder."
trap 'rm -rf "$TMP_DIR"' EXIT

log "Unpacking $ARCHIVE."
tar --no-same-owner -xzf "$ARCHIVE" -C "$TMP_DIR" || die "Could not unpack $ARCHIVE."

# The archive may have one top-level folder (the official layout) or the
# server files at its root. Find the program and take its folder.
PROGRAM="$(find "$TMP_DIR" -type f -name horizon-server | sort | head -n 1 || true)"
[ -n "$PROGRAM" ] || die "$ARCHIVE does not contain horizon-server."
SOURCE_DIR="$(cd "$(dirname "$PROGRAM")" && pwd -P)"

mkdir -p releases
rm -rf releases/nightly
mv "$SOURCE_DIR" releases/nightly

# The headless engine is horizon-engine; older archives call it horizon-client.
if [ -f releases/nightly/horizon-client ] && [ ! -e releases/nightly/horizon-engine ]; then
  mv releases/nightly/horizon-client releases/nightly/horizon-engine
fi
chmod +x releases/nightly/horizon-server
for file in horizon-engine horizon-prepare; do
  if [ -f "releases/nightly/$file" ]; then
    chmod +x "releases/nightly/$file"
  fi
done

# A relative link, so the server folder can be moved or renamed.
if [ -e current ] && [ ! -L current ]; then
  die "current exists and is not a symlink; move it away and run this again."
fi
ln -sfn releases/nightly current

rm -f "$ARCHIVE"
log "Horizon is installed in releases/nightly; current points at it."
