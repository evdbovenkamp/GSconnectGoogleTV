#!/usr/bin/env bash
# Check whether this computer still has a working connection to the Google
# TV configured in ~/.config/gsconnect/googletv.json (either over ADB, or
# to the GSConnect TV Companion app), and whether its current mute state
# can be read. Handy after the TV reboots or rejoins Wi-Fi, since both the
# ADB port and (less often) the TV's IP can change.
set -euo pipefail

CONFIG="$HOME/.config/gsconnect/googletv.json"

if [ ! -f "$CONFIG" ]; then
    echo "No config found at $CONFIG"
    echo "Copy config.example.json there and fill it in, or run pair-tv.sh."
    exit 1
fi

json_get() {
    local key="$1"
    if command -v jq >/dev/null 2>&1; then
        jq -r --arg k "$key" '.[$k] // empty' "$CONFIG"
    else
        sed -n "s/.*\"$key\"[[:space:]]*:[[:space:]]*\"\\?\\([^\",}]*\\)\"\\?.*/\\1/p" "$CONFIG" | head -1
    fi
}

METHOD=$(json_get method)
METHOD="${METHOD:-adb}"

if [ "$METHOD" = "app" ]; then
    HOST=$(json_get host)
    PORT=$(json_get port)
    PORT="${PORT:-58712}"
    TOKEN=$(json_get token)

    if [ -z "$HOST" ] || [ -z "$TOKEN" ]; then
        echo "Could not read \"host\"/\"token\" from $CONFIG"
        exit 1
    fi

    echo "Method: companion app"
    echo "Configured address: $HOST:$PORT"
    echo "Checking..."

    reply=$(timeout 6 bash -c '
        exec 9<>"/dev/tcp/$1/$2" || exit 1
        printf "%s PROBE\n" "$3" >&9
        head -n1 <&9
    ' _ "$HOST" "$PORT" "$TOKEN" 2>/dev/null || true)

    if [ -z "$reply" ]; then
        echo "FAILED to reach the app. Is it running on the TV, and is this"
        echo "computer on the same network? If the TV got a new IP address,"
        echo "update \"host\" in $CONFIG or re-run pair-tv.sh."
        exit 1
    elif [ "$reply" = "ERR bad token" ]; then
        echo "Reached the app, but it rejected the token in $CONFIG."
        echo "Re-check the token shown in the app and update $CONFIG, or"
        echo "re-run pair-tv.sh."
        exit 1
    else
        echo "OK: the app is reachable and the token is accepted."
    fi
else
    ADDRESS=$(json_get address)

    if [ -z "$ADDRESS" ]; then
        echo "Could not read \"address\" from $CONFIG"
        exit 1
    fi

    echo "Method: adb"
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
fi
