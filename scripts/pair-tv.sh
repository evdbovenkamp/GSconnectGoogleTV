#!/usr/bin/env bash
# Interactive setup wizard: pairs this computer with a Google TV over ADB
# Wireless debugging, verifies the connection, runs a quick live mute test,
# and writes ~/.config/gsconnect/googletv.json.
#
# Safe to re-run any time, e.g. after the TV reboots and its ADB port
# changes -- it will just reconnect and update the config.
set -euo pipefail

CONFIG_DIR="$HOME/.config/gsconnect"
CONFIG="$CONFIG_DIR/googletv.json"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }

if ! command -v adb >/dev/null 2>&1; then
    echo "adb (Android Platform Tools) is not installed."
    echo "On Debian/Ubuntu:  sudo apt install adb"
    exit 1
fi

echo
bold "=== Pair a Google TV with GSConnect ==="
echo
echo "Make sure Developer options are enabled on the TV (Settings > System >"
echo "About > tap the build number 7 times), and that 'Wireless debugging'"
echo "is turned on there (Settings > System > Developer options > Wireless"
echo "debugging)."
echo

read -rp "Has this TV already been paired with this computer before? [y/N] " already_paired
already_paired="${already_paired,,}"

if [[ "$already_paired" != "y" ]]; then
    echo
    echo "On the TV, open: Wireless debugging > 'Pair device with pairing code'."
    echo "That shows an IP:port and a 6-digit code."
    echo
    read -rp "IP:port for pairing (e.g. 192.168.1.50:37123): " pair_addr
    read -rp "Pairing code (6 digits): " pair_code

    echo
    echo "Pairing..."
    if ! adb pair "$pair_addr" "$pair_code"; then
        echo "Pairing failed. Check the IP, port and code and try again."
        exit 1
    fi
fi

echo
echo "Go back to the main 'Wireless debugging' screen on the TV. It shows a"
echo "DIFFERENT IP:port pair (separate from the pairing screen) -- that's the"
echo "one used for the actual connection."
echo
read -rp "IP:port to connect to (e.g. 192.168.1.50:39965): " address

echo
echo "Connecting..."
if ! adb connect "$address"; then
    echo "Connecting failed. Check that the IP/port is still correct (it"
    echo "changes after the TV reboots) and that you accepted the prompt on"
    echo "the TV."
    exit 1
fi

# The on-TV "allow debugging" prompt needs to be accepted before this works;
# adb connect above succeeds at the TCP level either way, so confirm with an
# actual command.
echo
echo "Checking that the connection really works..."
if ! adb -s "$address" shell true </dev/null 2>/dev/null; then
    echo "Connected, but the TV isn't accepting commands yet."
    echo "Confirm the 'Allow debugging?' prompt on the TV (ideally with"
    echo "'always allow from this computer') and run this script again."
    exit 1
fi

echo "OK, the connection works."
echo
adb -s "$address" shell dumpsys audio </dev/null 2>/dev/null | grep -A2 '^- STREAM_MUSIC:' || true

echo
read -rp "Run a live test? Turn on some sound on the TV and press Enter, or 'n' to skip: " do_test
if [[ "${do_test,,}" != "n" ]]; then
    echo "Muting..."
    adb -s "$address" shell input keyevent 164 </dev/null
    read -rp "Is the sound silent now? [y/N] " heard_mute
    echo "Restoring..."
    adb -s "$address" shell input keyevent 164 </dev/null
    if [[ "${heard_mute,,}" != "y" ]]; then
        echo
        echo "Hmm, no confirmed difference in sound. This TV's audio may be"
        echo "routed over HDMI-CEC to a soundbar/AVR that doesn't respond to"
        echo "the Android mute. See the README's Known limitations section."
    fi
fi

echo
read -rp "Also pause media during a call (in addition to muting)? [Y/n] " pause_media
if [[ "${pause_media,,}" == "n" ]]; then
    pause_media_json="false"
else
    pause_media_json="true"
fi

mkdir -p "$CONFIG_DIR"
cat > "$CONFIG" <<EOF
{
  "enabled": true,
  "address": "$address",
  "pauseMedia": $pause_media_json
}
EOF

echo
bold "Config written to $CONFIG"
echo
echo "Restart GSConnect's background service so this is active right away?"
read -rp "[Y/n] " restart_now
if [[ "${restart_now,,}" != "n" ]]; then
    pkill -f 'gsconnect.*service/daemon.js' 2>/dev/null || true
    echo "Done. It restarts automatically as soon as GSConnect needs it."
fi

echo
bold "All set! Call your phone to test it."
