#!/usr/bin/env bash
# Interactive setup wizard: connects this computer to a Google TV (either
# over ADB Wireless debugging, or via the GSConnect TV Companion app),
# verifies the connection, runs a quick live mute test, and writes
# ~/.config/gsconnect/googletv.json.
#
# Safe to re-run any time, e.g. after the TV reboots and its ADB port
# changes -- it will just reconnect and update the config.
set -euo pipefail

CONFIG_DIR="$HOME/.config/gsconnect"
CONFIG="$CONFIG_DIR/googletv.json"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }

write_config() {
    mkdir -p "$CONFIG_DIR"
    cat > "$CONFIG" <<EOF
$1
EOF
    echo
    bold "Config written to $CONFIG"
    echo
    read -rp "Restart GSConnect's background service so this is active right away? [Y/n] " restart_now
    if [[ "${restart_now,,}" != "n" ]]; then
        pkill -f 'gsconnect.*service/daemon.js' 2>/dev/null || true
        echo "Done. It restarts automatically as soon as GSConnect needs it."
    fi
    echo
    bold "All set! Call your phone to test it."
}

# --- "app" transport: one line in, one line out, with a short timeout ---
# Used both to probe reachability/token (with a harmless unknown command,
# so nothing on the TV actually changes) and to run the real live test.
# Runs in a separate bash -c so the /dev/tcp fd and a "timeout" covering both
# the connect and the read stay confined there -- doing this in the current
# shell would leak the fd and (via a bare "exec ... 2>/dev/null") silence
# this script's own prompts for the rest of the run.
app_request() {
    local host="$1" port="$2" token="$3" command="$4"
    timeout 6 bash -c '
        exec 9<>"/dev/tcp/$1/$2" || exit 1
        printf "%s %s\n" "$3" "$4" >&9
        head -n1 <&9
    ' _ "$host" "$port" "$token" "$command" 2>/dev/null
}

setup_adb() {
    if ! command -v adb >/dev/null 2>&1; then
        echo "adb (Android Platform Tools) is not installed."
        echo "On Debian/Ubuntu:  sudo apt install adb"
        exit 1
    fi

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

    write_config "{
  \"enabled\": true,
  \"method\": \"adb\",
  \"address\": \"$address\",
  \"pauseMedia\": $pause_media_json
}"
}

setup_app() {
    echo
    echo "This connects to the 'GSConnect TV Companion' app running on the TV,"
    echo "instead of using ADB. Install it once (see tv-companion-app/ and the"
    echo "README for how to build or sideload the APK), open it, and it will"
    echo "show an IP address, a port and a token on screen."
    echo
    echo "Optional: on the TV, grant it 'display over other apps' (Settings >"
    echo "Apps > Special app access > Display over other apps > GSConnect TV"
    echo "Companion > allow) to also show a 'Call' icon on screen while"
    echo "muted. Muting itself works without this."
    echo

    read -rp "TV's IP address (e.g. 192.168.1.50): " host
    read -rp "Port shown in the app [58712]: " port
    port="${port:-58712}"
    read -rp "Token shown in the app: " token

    echo
    echo "Checking that the app is reachable and the token is correct..."
    reply=$(app_request "$host" "$port" "$token" "PROBE") || {
        echo "Could not reach $host:$port. Is the app open on the TV, and is this"
        echo "computer on the same network?"
        exit 1
    }

    if [[ "$reply" == "ERR bad token" ]]; then
        echo "The app rejected the token. Double-check it (shown in the app,"
        echo "case-sensitive) and try again."
        exit 1
    elif [[ "$reply" != ERR* ]]; then
        echo "Unexpected reply from the app: '$reply'"
        echo "Continuing anyway, but double check the app and this computer are"
        echo "talking to the same thing."
    fi

    echo "OK, the app is reachable and the token is correct."
    echo
    read -rp "Run a live test? Turn on some sound on the TV and press Enter, or 'n' to skip: " do_test
    if [[ "${do_test,,}" != "n" ]]; then
        echo "Muting (and pausing, if enabled in the app)..."
        app_request "$host" "$port" "$token" "CALL_START" >/dev/null
        read -rp "Is the sound silent now? [y/N] " heard_mute
        echo "Restoring..."
        app_request "$host" "$port" "$token" "CALL_END" >/dev/null
        if [[ "${heard_mute,,}" != "y" ]]; then
            echo
            echo "Hmm, no confirmed difference in sound. This TV's audio may be"
            echo "routed over HDMI-CEC to a soundbar/AVR that doesn't respond to"
            echo "the Android mute. See the README's Known limitations section."
        fi
    fi

    echo
    echo "Note: whether media is also paused during a call is controlled by the"
    echo "'Also pause media during calls' checkbox in the app itself, not here."

    write_config "{
  \"enabled\": true,
  \"method\": \"app\",
  \"host\": \"$host\",
  \"port\": $port,
  \"token\": \"$token\"
}"
}

echo
bold "=== Connect a Google TV to GSConnect ==="
echo
echo "Two ways to connect:"
echo "  1) ADB (Wireless debugging) -- works right away, nothing to install on"
echo "     the TV, but Wireless debugging has to stay switched on."
echo "  2) Companion app -- install a small app on the TV once; after that,"
echo "     Wireless debugging can be switched off again."
echo
read -rp "Which one? [1/2] " method
case "$method" in
    2) setup_app ;;
    *) setup_adb ;;
esac
