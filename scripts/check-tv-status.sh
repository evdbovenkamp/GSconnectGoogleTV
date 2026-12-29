#!/usr/bin/env bash
# Check whether this computer still has a working ADB connection to the
# Google TV configured in ~/.config/gsconnect/googletv.json, and whether
# its current mute state can be read. Handy after the TV reboots or
# rejoins Wi-Fi, since the "Wireless debugging" port can change.
set -euo pipefail

CONFIG="$HOME/.config/gsconnect/googletv.json"

if [ ! -f "$CONFIG" ]; then
    echo "No config found at $CONFIG"
    echo "Copy config.example.json there and fill in your TV's address."
    exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
    ADDRESS=$(sed -n 's/.*"address"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$CONFIG")
else
    ADDRESS=$(jq -r '.address' "$CONFIG")
fi

if [ -z "${ADDRESS:-}" ] || [ "$ADDRESS" = "null" ]; then
    echo "Could not read \"address\" from $CONFIG"
    exit 1
fi

echo "Configured address: $ADDRESS"
echo "Connecting..."

if ! adb connect "$ADDRESS"; then
    echo "FAILED to connect. If the TV rebooted or changed networks, the"
    echo "Wireless debugging port probably changed: check Settings >"
    echo "System > Developer options > Wireless debugging on the TV and"
    echo "update \"address\" in $CONFIG (no re-pairing needed, just the port)."
    exit 1
fi

echo
echo "Current STREAM_MUSIC state:"
adb -s "$ADDRESS" shell dumpsys audio </dev/null 2>/dev/null | grep -A2 '^- STREAM_MUSIC:' || {
    echo "Connected, but could not read audio state (dumpsys output format"
    echo "may differ on this device)."
}
