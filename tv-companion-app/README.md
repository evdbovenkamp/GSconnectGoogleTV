# GSConnect TV Companion

A minimal Android app for a Google TV / Android TV device. It listens on a
local TCP port for two commands from the [gsconnect-googletv](../README.md)
project running on your PC — "a call started" and "a call ended" — and mutes
(and optionally pauses) this TV accordingly, using Android's own
`AudioManager` APIs. No third-party dependencies, no AndroidX, pure Java.

Installing this app lets you turn off "Wireless debugging" on the TV
afterwards — the [ADB transport](../README.md) needs it to stay on, this app
doesn't.

## What it does

- Runs as a foreground service (visible, low-priority notification) that
  starts automatically on boot — you don't need to open the app again after
  a TV reboot.
- While muted (and/or paused) for a call: shows a small "Call" icon in the
  middle of the screen, so it's obvious on the TV itself that this is
  happening and why. This needs the "display over other apps" permission
  (Settings → Apps → Special app access → Display over other apps →
  GSConnect TV Companion → allow); without it, muting/pausing still work
  exactly the same, you just don't get the on-screen icon. There's also a
  notification while muted, but on this project's test device high-priority
  notifications don't show as an on-screen banner — it only shows up if you
  open the notification shade, so don't rely on it as the visible indicator.
- Listens on TCP port `58712` for one line at a time: `<token> CALL_START` or
  `<token> CALL_END`.
- `CALL_START`: mutes `STREAM_MUSIC` if it wasn't already muted, and (if the
  "Also pause media during calls" checkbox is on) pauses playback if
  something was actually playing.
- `CALL_END`: undoes only what that `CALL_START` actually changed — so a TV
  that was already muted (or already paused) for some unrelated reason stays
  that way.
- Two safety nets against the TV being stuck muted if a `CALL_END` is ever
  lost (eg. a brief network drop on the PC side): raising the volume (on the
  remote, another app, Settings — anything) while muted for a call restores
  everything immediately, same as a real `CALL_END`; and if nothing
  restores it within 3 hours, it restores itself automatically.
- Pausing tries two mechanisms: a media-button event (needs the playing app
  to have an active `MediaSession`) and requesting transient audio focus
  (the standard Android way of asking whatever's playing to pause/duck for
  an interruption). Muting never depends on either, so it's always
  reliable even on an app where pause isn't — see the main
  [README](../README.md#known-limitations).
- The token is generated on first launch, stored in the app, and compared in
  constant time. Any other request gets `ERR bad token` or `ERR unknown
  command`.

## Building the APK

Requires a JDK 17 and an Android SDK with platform 34 and build-tools
34.0.0 — the included `gradlew` wrapper downloads Gradle itself, but **not**
the Android SDK, which has to exist beforehand and be pointed at.

If you already have Android Studio, you already have an SDK; find its path
under Settings → Languages & Frameworks → Android SDK, and skip to "Build"
below.

**No Android Studio?** Get the SDK's command-line tools from
<https://developer.android.com/studio#command-tools> (bottom of the page,
not the full IDE), then:

```sh
mkdir -p ~/android-sdk/cmdline-tools
unzip commandlinetools-*.zip -d ~/android-sdk/cmdline-tools
mv ~/android-sdk/cmdline-tools/cmdline-tools ~/android-sdk/cmdline-tools/latest

yes | ~/android-sdk/cmdline-tools/latest/bin/sdkmanager --sdk_root=$HOME/android-sdk \
    "platform-tools" "platforms;android-34" "build-tools;34.0.0" --licenses
```

**Build:**

```sh
cd tv-companion-app
JAVA_HOME=/path/to/jdk-17 ANDROID_HOME=$HOME/android-sdk ./gradlew assembleDebug
```

The APK ends up at `app/build/outputs/apk/debug/app-debug.apk`. It's signed
with Gradle's own debug key, which is fine for sideloading on your own TV but
not for distribution through an app store.

## Installing it on the TV

You need "Wireless debugging" turned on for this step (Settings → System →
Developer options → Wireless debugging; unlock Developer options first via
About → tap the build number several times).

```sh
adb connect <tv-ip>:<port>      # port shown on the Wireless debugging screen
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

**If `adb install` hangs for a long time:** reboot the TV once and try again
with the (likely different) new Wireless debugging port first — Android TV
boxes can get their own ADB daemon into a stuck state after being up a long
time, which looks exactly like a hung install. A reboot clears it.

**No ADB at all, or it still won't cooperate?** Serve the APK over HTTP from
your PC and install it with a file manager on the TV instead:

```sh
cd app/build/outputs/apk/debug
python3 -m http.server 8000
```

Then, on the TV, open a file manager or sideloading app (e.g. "Downloader")
and browse to `http://<your-pc-ip>:8000/app-debug.apk`.

**After updating the APK** (e.g. `adb install -r` with a new build), the
service restarts itself automatically within a few seconds — no need to
reopen the app, unless you force-stopped it first (Android then suppresses
that automatic restart; open the app once manually in that case).

## First run

Open "GSConnect TV Companion" from the TV's app list once. It shows:

- the TV's local IP address and the port (`58712`) it's listening on,
- a token (tap "Generate new token" to make a new one — you'll need to update
  `~/.config/gsconnect/googletv.json` on the PC if you do),
- a checkbox for whether to also pause media during calls.

Then on the PC, run `../scripts/pair-tv.sh` and choose the "Companion app"
option, or fill in `~/.config/gsconnect/googletv.json` by hand:

```json
{
  "enabled": true,
  "method": "app",
  "host": "192.168.1.50",
  "port": 58712,
  "token": "<shown in the app>"
}
```

After that, Wireless debugging can be switched off on the TV — the app
doesn't need it.

## Security notes

- The token travels in **cleartext** on your LAN (no TLS) — this is meant for
  a trusted home network, not a shared or untrusted one. Treat it like any
  other unauthenticated-looking local service: don't forward port `58712`
  through your router.
- A DHCP reservation for the TV (so its IP address doesn't change) avoids
  having to update `host` in the config after every router reboot.
- The protocol only has two commands and a bounded line length; see
  `app/src/main/java/.../MuteService.java` and `Protocol.java`.
