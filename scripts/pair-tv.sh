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
bold "=== Google TV koppelen aan GSConnect ==="
echo
echo "Zorg dat op de TV Developer options aan staan (Instellingen > Systeem >"
echo "Over > 7x op het build-nummer tikken), en daar 'Wireless debugging' aan"
echo "staat (Instellingen > Systeem > Developer options > Wireless debugging)."
echo

read -rp "Is deze TV al eerder gepaird met dit apparaat? [j/N] " already_paired
already_paired="${already_paired,,}"

if [[ "$already_paired" != "j" && "$already_paired" != "y" ]]; then
    echo
    echo "Open op de TV: Wireless debugging > 'Pair device with pairing code'."
    echo "Dat toont een IP:poort en een 6-cijferige code."
    echo
    read -rp "IP:poort voor pairen (bv. 192.168.1.50:37123): " pair_addr
    read -rp "Pairingcode (6 cijfers): " pair_code

    echo
    echo "Pairen..."
    if ! adb pair "$pair_addr" "$pair_code"; then
        echo "Pairen is mislukt. Controleer IP, poort en code en probeer opnieuw."
        exit 1
    fi
fi

echo
echo "Ga terug naar het hoofdscherm van 'Wireless debugging' op de TV. Daar"
echo "staat een ANDER IP:poort-paar (los van het pairing-scherm) -- dat is"
echo "voor de daadwerkelijke verbinding."
echo
read -rp "IP:poort om te verbinden (bv. 192.168.1.50:39965): " address

echo
echo "Verbinden..."
if ! adb connect "$address"; then
    echo "Verbinden is mislukt. Controleer of het IP/poort nog klopt (dit"
    echo "ververst na een herstart van de TV) en of je de prompt op de TV"
    echo "hebt geaccepteerd."
    exit 1
fi

# Accept the on-TV "allow debugging" prompt before this works; adb connect
# above succeeds at the TCP level either way, so confirm with a real command.
echo
echo "Controleren of de verbinding echt werkt..."
if ! adb -s "$address" shell true </dev/null 2>/dev/null; then
    echo "Verbonden, maar de TV accepteert nog geen commando's."
    echo "Bevestig het 'Allow debugging?'-pop-up op de TV (idealiter met"
    echo "'always allow from this computer') en run dit script opnieuw."
    exit 1
fi

echo "OK, verbinding werkt."
echo
adb -s "$address" shell dumpsys audio </dev/null 2>/dev/null | grep -A2 '^- STREAM_MUSIC:' || true

echo
read -rp "Live test doen? Zet geluid aan op de TV en druk Enter, of 'n' om over te slaan: " do_test
if [[ "${do_test,,}" != "n" ]]; then
    echo "Muten..."
    adb -s "$address" shell input keyevent 164 </dev/null
    read -rp "Is het geluid nu stil? [j/N] " heard_mute
    echo "Terugzetten..."
    adb -s "$address" shell input keyevent 164 </dev/null
    if [[ "${heard_mute,,}" != "j" && "${heard_mute,,}" != "y" ]]; then
        echo
        echo "Hmm, geen bevestigd geluidsverschil. Mogelijk loopt het geluid"
        echo "van deze TV via HDMI-CEC naar een soundbar/AVR die niet"
        echo "reageert op de Android-mute. Check de README (Known limitations)."
    fi
fi

echo
read -rp "Ook media pauzeren bij een gesprek (naast muten)? [J/n] " pause_media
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
bold "Config weggeschreven naar $CONFIG"
echo
echo "GSConnect's achtergrondproces herstarten zodat dit meteen actief is?"
read -rp "[J/n] " restart_now
if [[ "${restart_now,,}" != "n" ]]; then
    pkill -f 'gsconnect.*service/daemon.js' 2>/dev/null || true
    echo "Gedaan. Het proces start vanzelf opnieuw zodra GSConnect het nodig heeft."
fi

echo
bold "Klaar! Bel je telefoon om te testen."
