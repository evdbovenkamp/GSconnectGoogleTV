# gsconnect-googletv

Mute (and optionally pause) your Google TV automatically when your phone rings or
is in a call, using [GSConnect](https://github.com/GSConnect/gnome-shell-extension-gsconnect)
on GNOME.

GSConnect already lowers/mutes your Ubuntu desktop's own volume while your phone
rings (the "Telephony" plugin). This project adds the same behaviour for a
Google TV / Android TV device on your local network, controlled over ADB.

When the call ends, it's restored automatically.

## How it works

It's a small patch to GSConnect's own `telephony.js` plugin, plus one new file
(`service/components/googletv.js`) that follows the exact same pattern GSConnect
already uses for its PulseAudio and MPRIS components. The plugin calls it at the
same two points it already mutes your desktop volume and pauses desktop media
players: when a call starts ringing/is answered, and when it ends.

The TV itself is controlled with `adb shell input keyevent ...`:

- `KEYCODE_VOLUME_MUTE` (164) is a real toggle, not a "set muted" command, so
  it's never pressed blind: before every mute/restore, the TV's own reported
  mute state is read (`dumpsys audio`, `STREAM_MUSIC: Muted`). It only mutes
  (and later restores) if the TV wasn't already muted for some unrelated
  reason, and only presses the key when the actual state disagrees with what's
  wanted — so it's safe how ever many ringing/talking events fire in between,
  and it won't unmute a TV you'd muted yourself before the call.
- `KEYCODE_MEDIA_PAUSE` / `KEYCODE_MEDIA_PLAY` (127 / 126), optional, pauses
  playback (e.g. a paused YouTube/Netflix video) instead of just muting.

No pairing library, no Chromecast/Cast SDK, no extra Python dependency — just
`adb`, which is already on most Linux desktops.

## Requirements

- GSConnect installed as an unpacked GNOME Shell extension (from
  [extensions.gnome.org](https://extensions.gnome.org/) or built from source).
  This does **not** work with a Flatpak-sandboxed install unless `adb` is
  reachable from inside the sandbox.
- `adb` (Android Platform Tools) installed on the Linux machine.
- A Google TV / Android TV device on the same local network, with
  **Wireless debugging** enabled (Settings → System → Developer options).
  You need Developer options unlocked first (About → click the build number
  several times).

## Setup

On the TV you need **Developer options** unlocked (Settings → System → About
→ tap the build number several times), and then **Wireless debugging** turned
on (Settings → System → Developer options → Wireless debugging).

### 1. Install the GSConnect patch

```sh
git clone <this-repo>
cd gsconnect-googletv
./install.sh
```

By default this patches
`~/.local/share/gnome-shell/extensions/gsconnect@andyholmes.github.io`. Pass a
different path as an argument if yours lives elsewhere.

### 2. Run the pairing wizard

```sh
./scripts/pair-tv.sh
```

This walks you through:

- pairing with the TV's "pair device with pairing code" screen (one-time;
  skip this step on a re-run if you've already paired this TV before),
- connecting with the TV's main Wireless debugging IP:port,
- confirming the TV actually accepts commands,
- an optional live mute test (mutes the TV for a few seconds so you can
  confirm by ear, then un-mutes),
- asking whether to also pause media playback during calls,
- writing `~/.config/gsconnect/googletv.json` for you,
- restarting GSConnect's background service so it's active immediately.

Prefer to do it by hand, or scripting this for something else? That's all it
really runs:

```sh
# one-time pairing, from the TV's "pairing code" screen
adb pair <ip>:<pairing-port> <code>

# connect, from the TV's main Wireless debugging screen (different port!)
adb connect <ip>:<connect-port>
```

then a `~/.config/gsconnect/googletv.json` like:

```json
{
  "enabled": true,
  "address": "192.168.1.50:39965",
  "pauseMedia": true
}
```

> **Port drift:** the connect port tends to change after the TV reboots or
> rejoins Wi-Fi (the pairing itself is remembered, so you won't need the
> 6-digit code again). Re-run `./scripts/pair-tv.sh`, or
> `scripts/check-tv-status.sh` to check first, if muting silently stops
> working.

### 3. Test

Call your phone. The TV should mute (and pause, if enabled) while it's
ringing, and restore when the call ends — whether you answer, decline, or it's
missed. You'll also see it noted in GSConnect's own call notification
("Incoming call" / "TV volume muted").

## Uninstall

```sh
./uninstall.sh
```

Restores the original `telephony.js` / `components/index.js` from the backup
`install.sh` made, and removes `googletv.js`. Your
`~/.config/gsconnect/googletv.json` is left in place (harmless, just unused);
delete it yourself if you want it gone.

## Security notes

- "Wireless debugging" grants full shell access to the TV to any device it
  authorizes. Only pair it with computers you trust, on a network you trust.
  Don't port-forward the ADB port to the internet.
- This project only ever sends `input keyevent` presses (volume mute, media
  pause/play) and never reads anything off the TV beyond its own audio-mute
  state, for its own verification.

## Known limitations

- **Port drift**: the Wireless debugging connect port can change after a TV
  reboot or Wi-Fi reconnect. If muting silently stops working, run
  `scripts/check-tv-status.sh` and update `address` in the config.
- **Resume isn't guaranteed to be "safe"**: if you paused something yourself
  right as the phone started ringing, the automatic "resume" on hang-up may
  resume it even though you'd wanted it paused. This mirrors a limitation
  GSConnect's own desktop media-pause feature already has and documents.
- **CEC/soundbar audio paths**: this mutes the TV's own Android audio stream.
  If your actual sound output is a soundbar/AVR controlled over HDMI-CEC
  rather than the TV's own speakers, behaviour depends on whether your setup
  passes the mute state through CEC. Verified working on a Google TV
  streaming device outputting over HDMI to a TV; your setup may differ.
- **GSConnect updates overwrite this patch.** extensions.gnome.org (and
  GSConnect's own update mechanism) replaces `telephony.js` and
  `components/index.js` wholesale, silently dropping this integration. After
  any GSConnect update, just re-run `./install.sh` (safe to run repeatedly;
  `patch -N` skips a patch that's already applied). `uninstall.sh` reverts by
  applying the patches in reverse rather than restoring a saved copy, so it
  stays correct even across GSConnect updates.
- Only tested against the GSConnect version current as of this writing. If
  upstream changes those two files significantly, the patches in
  `gsconnect-googletv/patches/*.patch` may fail to apply — open the patch
  file, see the few lines of context it expects, and apply the same hook by
  hand.

## License

GPL-2.0-or-later, matching [GSConnect](https://github.com/GSConnect/gnome-shell-extension-gsconnect)
itself, since this patches and redistributes modified copies of its source
files. See `LICENSE`.

This project is not affiliated with the GSConnect project or Google.
