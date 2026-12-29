#!/usr/bin/env bash
# Reverts install.sh: removes the googletv.js component and restores the
# original telephony.js / components/index.js from backup.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXT_DIR="${1:-$HOME/.local/share/gnome-shell/extensions/gsconnect@andyholmes.github.io}"
BACKUP_DIR="$SCRIPT_DIR/.backup"

if [ -f "$BACKUP_DIR/telephony.js.orig" ]; then
    cp "$BACKUP_DIR/telephony.js.orig" "$EXT_DIR/service/plugins/telephony.js"
    echo "Restored service/plugins/telephony.js"
fi

if [ -f "$BACKUP_DIR/index.js.orig" ]; then
    cp "$BACKUP_DIR/index.js.orig" "$EXT_DIR/service/components/index.js"
    echo "Restored service/components/index.js"
fi

rm -f "$EXT_DIR/service/components/googletv.js"
echo "Removed service/components/googletv.js"

echo
echo "Your config at ~/.config/gsconnect/googletv.json was left in place"
echo "(harmless once unused) -- delete it yourself if you want it gone."
echo
echo "Restart GSConnect's service process:"
echo "  pkill -f 'gsconnect.*service/daemon.js'"
