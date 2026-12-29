#!/usr/bin/env bash
# Installs the Google TV mute-on-call integration into a local GSConnect
# GNOME Shell extension install.
#
# This patches two files GSConnect ships (service/plugins/telephony.js and
# service/components/index.js) and adds one new file
# (service/components/googletv.js). The patches are generated against the
# GSConnect version current as of writing; if GSConnect has since changed
# those files, applying may fail -- see README.md for how to patch by hand.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXT_DIR="${1:-$HOME/.local/share/gnome-shell/extensions/gsconnect@andyholmes.github.io}"

if [ ! -f "$EXT_DIR/metadata.json" ] || ! grep -q '"gsconnect@andyholmes.github.io"' "$EXT_DIR/metadata.json"; then
    echo "Does not look like a GSConnect install: $EXT_DIR"
    echo "Pass the extension directory as an argument, e.g.:"
    echo "  ./install.sh ~/.local/share/gnome-shell/extensions/gsconnect@andyholmes.github.io"
    exit 1
fi

BACKUP_DIR="$SCRIPT_DIR/.backup"
mkdir -p "$BACKUP_DIR"

for f in service/plugins/telephony.js service/components/index.js; do
    if [ ! -f "$BACKUP_DIR/$(basename "$f").orig" ]; then
        cp "$EXT_DIR/$f" "$BACKUP_DIR/$(basename "$f").orig"
    fi
done

echo "Copying service/components/googletv.js..."
cp "$SCRIPT_DIR/gsconnect-googletv/service/components/googletv.js" \
   "$EXT_DIR/service/components/googletv.js"

echo "Applying patches..."
if ! patch -p1 -N -d "$EXT_DIR" < "$SCRIPT_DIR/gsconnect-googletv/patches/telephony.patch"; then
    echo "telephony.patch failed to apply (already applied, or GSConnect changed upstream)."
fi
if ! patch -p1 -N -d "$EXT_DIR" < "$SCRIPT_DIR/gsconnect-googletv/patches/components-index.patch"; then
    echo "components-index.patch failed to apply (already applied, or GSConnect changed upstream)."
fi

CONFIG="$HOME/.config/gsconnect/googletv.json"
mkdir -p "$HOME/.config/gsconnect"
if [ ! -f "$CONFIG" ]; then
    cp "$SCRIPT_DIR/config.example.json" "$CONFIG"
    echo
    echo "Wrote template config to $CONFIG -- edit it with your TV's"
    echo "address before this does anything (see README.md)."
fi

echo
echo "Done. Restart GSConnect's service process so it picks up the change:"
echo "  pkill -f 'gsconnect.*service/daemon.js'"
echo "(it restarts automatically next time GSConnect needs it, e.g. when"
echo "your phone reconnects)."
