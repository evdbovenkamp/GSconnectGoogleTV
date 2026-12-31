# gsconnect-googletv

Mute (and optionally pause) your Google TV automatically when your phone rings or
is in a call, using [GSConnect](https://github.com/GSConnect/gnome-shell-extension-gsconnect)
on GNOME.

GSConnect already lowers/mutes your Ubuntu desktop's own volume while your phone
rings (the "Telephony" plugin). This project adds the same behaviour for a
Google TV / Android TV device on your local network, two ways:

- **ADB** — nothing to install on the TV, but "Wireless debugging" has to
  stay switched on.
- **Companion app** — install a small app on the TV once (`tv-companion-app/`
  in this repo); after that, Wireless debugging can be switched off again.

When the call ends, it's restored automatically.

## How it works

It's a small patch to GSConnect's own `telephony.js` plugin, plus one new file
(`service/components/googletv.js`) that follows the exact same pattern GSConnect
already uses for its PulseAudio and MPRIS components. The plugin calls it at the
same two points it already mutes your desktop volume and pauses desktop media
players: when a call starts ringing/is answered, and when it ends. Which
transport it uses is picked per-TV in `~/.config/gsconnect/googletv.json`.

**ADB transport** controls the TV with `adb shell input keyevent ...`:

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

**Companion-app transport** sends a one-line, token-authenticated request
(`CALL_START` / `CALL_END`) over a plain local TCP socket to a small app
running on the TV (`tv-companion-app/`). The app itself decides what to do
using Android's own `AudioManager` — `adjustStreamVolume(..., ADJUST_MUTE/
ADJUST_UNMUTE, ...)` (a real set, not a toggle) for muting, and for an
optional pause/resume, both a media-button event (`dispatchMediaKeyEvent()`,
for an app with an active `MediaSession`) and requesting transient audio
focus (the standard way to ask whatever's playing to pause/duck for an
interruption, for apps without one) — and keeps track on-device of what it
actually changed, so it's safe the same way the ADB transport is. It starts
automatically on boot (no need to open the app after a TV reboot), and once
it's installed, ADB / Wireless debugging is no longer needed at all. While
muted it also shows a "Call" icon on screen (needs the TV's "display over
other apps" permission; optional, muting works without it), so it's obvious
on the TV itself why the sound just cut out. There's also a notification,
but it doesn't reliably show as an on-screen banner — the on-screen icon is
what actually makes this visible.

## Requirements

- GSConnect installed as an unpacked GNOME Shell extension (from
  [extensions.gnome.org](https://extensions.gnome.org/) or built from source).
  This does **not** work with a Flatpak-sandboxed install unless `adb` (ADB
  transport) or outbound TCP (companion-app transport) is reachable from
  inside the sandbox.
- A Google TV / Android TV device on the same local network.
- For the **ADB transport**: `adb` (Android Platform Tools) installed on the
  Linux machine, and **Wireless debugging** enabled on the TV (Settings →
  System → Developer options; unlock Developer options first via About → tap
  the build number several times).
- For the **companion-app transport**: the app installed on the TV (see
  `tv-companion-app/README.md` to build the APK, and below to sideload it).
  Wireless debugging is only needed to install it, not to use it afterwards.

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

### 2. Connect it to the TV

```sh
./scripts/pair-tv.sh
```

This asks which transport to use, then walks you through it:

- **ADB**: pairing with the TV's "pair device with pairing code" screen
  (one-time; skip this on a re-run if already paired), connecting with the
  TV's main Wireless debugging IP:port, confirming the TV actually accepts
  commands, an optional live mute test, and asking whether to also pause
  media playback during calls.
- **Companion app**: see [`tv-companion-app/README.md`](tv-companion-app/README.md)
  to build and sideload the app first. The wizard then asks for the IP, port
  and token shown in the app, checks both are correct without touching the
  TV's audio, and runs the same optional live test.

Either way it finishes by writing `~/.config/gsconnect/googletv.json` and
restarting GSConnect's background service so it's active immediately.

Prefer to do it by hand, or scripting this for something else? For ADB,
that's all it really runs:

```sh
# one-time pairing, from the TV's "pairing code" screen
adb pair <ip>:<pairing-port> <code>

# connect, from the TV's main Wireless debugging screen (different port!)
adb connect <ip>:<connect-port>
```

then a `~/.config/gsconnect/googletv.json` like one of these (see
`config.example.json` for the ADB one; the companion-app one is only in this
README since its token is sensitive and shouldn't be guessed at):

```json
{
  "enabled": true,
  "method": "adb",
  "address": "192.168.1.50:39965",
  "pauseMedia": true
}
```

```json
{
  "enabled": true,
  "method": "app",
  "host": "192.168.1.50",
  "port": 58712,
  "token": "<shown in the app>"
}
```

> **Port/address drift:** the ADB connect port tends to change after the TV
> reboots or rejoins Wi-Fi (pairing itself is remembered, so no 6-digit code
> needed again). The companion app's IP can drift too if the TV doesn't have
> a fixed/reserved address. Re-run `./scripts/pair-tv.sh`, or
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

Reverses the patches against `telephony.js` / `components/index.js` (so this
stays correct even if GSConnect itself was updated in between) and removes
`googletv.js`. Your
`~/.config/gsconnect/googletv.json` is left in place (harmless, just unused);
delete it yourself if you want it gone.

If you installed the companion app, uninstall it from the TV separately
(Settings → Apps → GSConnect TV Companion → Uninstall), the same as any
other Android app — this project's `uninstall.sh` only touches the PC side.

## Security notes

- "Wireless debugging" grants full shell access to the TV to any device it
  authorizes. Only pair it with computers you trust, on a network you trust.
  Don't port-forward the ADB port to the internet.
- This project's ADB transport only ever sends `input keyevent` presses
  (volume mute, media pause/play) and never reads anything off the TV beyond
  its own audio-mute state, for its own verification.
- The companion-app transport's token travels in cleartext on your LAN (no
  TLS) — fine for a trusted home network, not for a shared or untrusted one.
  Don't port-forward its port either. See `tv-companion-app/README.md` for
  details.

## Known limitations

- **Port drift**: the Wireless debugging connect port can change after a TV
  reboot or Wi-Fi reconnect. If muting silently stops working, run
  `scripts/check-tv-status.sh` and update `address` in the config.
- **ADB daemon can get stuck after a long time powered on**, in a way that
  makes every `adb install`/`adb shell am ...` hang indefinitely (plain
  commands like `adb shell echo` keep working, which makes this confusing).
  A TV reboot clears it. Only matters while setting things up over ADB (the
  companion app, once installed, doesn't depend on ADB at all).
- **Resume isn't guaranteed to be "safe"**: if you paused something yourself
  right as the phone started ringing, the automatic "resume" on hang-up may
  resume it even though you'd wanted it paused. This mirrors a limitation
  GSConnect's own desktop media-pause feature already has and documents.
- **Pause depends on how the playing app behaves, not just on which app it
  is**: the companion app tries two independent mechanisms -- a media-button
  event (only reaches an app with an active `MediaSession`) and requesting
  transient audio focus (the standard Android way to say "something more
  important wants this now", which a well-behaved player should pause or
  duck for). Muting never depends on either; it sets the volume stream
  directly, which is why it's always reliable even when pause isn't. Tested
  working, via the focus request, against an app on this project's test
  device that had no `MediaSession` at all.
- **CEC/soundbar audio paths**: this mutes the TV's own Android audio stream.
  If your actual sound output is a soundbar/AVR controlled over HDMI-CEC
  rather than the TV's own speakers, behaviour depends on whether your setup
  passes the mute state through CEC. Verified working on a Google TV
  streaming device outputting over HDMI to a TV; your setup may differ.
- **A failed delivery to the companion app is logged, not silent**: if a
  `CALL_START`/`CALL_END` can't reach the TV (eg. a brief network drop),
  it's logged via `logError()` regardless of GSConnect's debug setting —
  check `journalctl --user` for `GoogleTV.muteVolume`/`GoogleTV.restore` if
  muting ever seems to get stuck. The companion app also has its own
  safety nets for a lost `CALL_END` specifically — see its
  [README](tv-companion-app/README.md#what-it-does).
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
