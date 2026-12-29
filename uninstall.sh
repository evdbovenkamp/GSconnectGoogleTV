#!/usr/bin/env bash
# Reverts install.sh: removes the googletv.js component and un-patches
# telephony.js / components/index.js.
#
# Uses `patch -R` against this project's own patch files rather than a
# saved backup copy, so it still works correctly even if GSConnect itself
# has been updated since install.sh ran (a saved backup would be stale and
# silently undo that update too).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXT_DIR="${1:-$HOME/.local/share/gnome-shell/extensions/gsconnect@andyholmes.github.io}"

echo "Reverting patches..."
if ! patch -R -p1 -N -d "$EXT_DIR" < "$SCRIPT_DIR/gsconnect-googletv/patches/telephony.patch"; then
    echo "telephony.patch did not revert cleanly -- GSConnect may have been"
    echo "updated since. Restore service/plugins/telephony.js from a GSConnect"
    echo "reinstall/update instead, or edit out the 3 googletv-related blocks"
    echo "by hand (search for 'googletv' in that file)."
fi
if ! patch -R -p1 -N -d "$EXT_DIR" < "$SCRIPT_DIR/gsconnect-googletv/patches/components-index.patch"; then
    echo "components-index.patch did not revert cleanly -- same as above,"
    echo "but for service/components/index.js."
fi

rm -f "$EXT_DIR/service/components/googletv.js"
echo "Removed service/components/googletv.js"

echo
echo "Your config at ~/.config/gsconnect/googletv.json was left in place"
echo "(harmless once unused) -- delete it yourself if you want it gone."
echo
echo "Restart GSConnect's service process:"
echo "  pkill -f 'gsconnect.*service/daemon.js'"
