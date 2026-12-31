// SPDX-FileCopyrightText: GSConnect Developers https://github.com/GSConnect
//
// SPDX-License-Identifier: GPL-2.0-or-later

import Gio from 'gi://Gio';
import GLib from 'gi://GLib';

import Config from '../../config.js';


const CONFIG_PATH = GLib.build_filenamev([Config.CONFIGDIR, 'googletv.json']);

// Android KeyEvent codes (frameworks/base/core/java/android/view/KeyEvent.java)
const KEYCODE_MEDIA_PLAY = 126;
const KEYCODE_MEDIA_PAUSE = 127;
const KEYCODE_VOLUME_MUTE = 164;

const ADB_TIMEOUT = 4; // seconds, per adb invocation
const APP_TIMEOUT = 4; // seconds, per companion-app TCP request
const APP_DEFAULT_PORT = 58712;


/**
 * A small controller that mutes/restores a Google TV (or other Android TV
 * device) while the phone is ringing or in a call. Used by the Telephony
 * plugin.
 *
 * Two transports are supported, chosen by "method" in
 * `~/.config/gsconnect/googletv.json` (see config.example.json for both):
 *
 * "adb" (default) drives the TV over ADB (`adb shell input keyevent`).
 * Nothing to install on the TV, but requires Wireless debugging to stay on:
 *
 *     {
 *       "enabled": true,
 *       "method": "adb",
 *       "address": "192.168.1.50:39965",
 *       "pauseMedia": true
 *     }
 *
 * "app" talks to the "GSConnect TV Companion" app (see tv-companion-app/ in
 * this project) over a small local TCP protocol. Requires installing that
 * app once, but Wireless debugging can then be switched off:
 *
 *     {
 *       "enabled": true,
 *       "method": "app",
 *       "host": "192.168.1.50",
 *       "port": 58712,
 *       "token": "<shown in the app>"
 *     }
 *
 * In "app" mode the TV app's own "Also pause media" setting decides whether
 * media is paused, and it keeps track of what it actually changed; the
 * `pauseMedia` key is ignored there so there is only one place that
 * decides. In "adb" mode, pairing (`adb pair <ip>:<pairing-port> <code>`)
 * only has to be done once; ADB remembers it on this computer. In either
 * mode the TV's address/port can change after it reboots or rejoins
 * Wi-Fi; see scripts/check-tv-status.sh in this project.
 */
export default class GoogleTV {
    constructor() {
        // "adb" mode only: whether *we* muted/paused the TV (and so should
        // be the one to undo it), as opposed to it already being
        // muted/playing-paused for some unrelated reason when the call
        // started. "app" mode keeps that state on the TV instead.
        this._mutedByUs = false;
        this._pausedByUs = false;
        this._queue = Promise.resolve();

        this._launcher = new Gio.SubprocessLauncher({
            flags: Gio.SubprocessFlags.STDOUT_PIPE |
                   Gio.SubprocessFlags.STDERR_MERGE,
        });

        this._loadConfig();
    }

    /**
     * Whether a usable configuration was found. The Telephony plugin (and
     * its notification text) checks this before doing anything.
     */
    get enabled() {
        return this._enabled;
    }

    _loadConfig() {
        this._enabled = false;
        this._method = 'adb';
        this._address = null;
        this._pauseMedia = false;
        this._host = null;
        this._port = APP_DEFAULT_PORT;
        this._token = null;

        try {
            const file = Gio.File.new_for_path(CONFIG_PATH);
            const [, contents] = file.load_contents(null);
            const config = JSON.parse(new TextDecoder().decode(contents));

            this._method = (config.method === 'app') ? 'app' : 'adb';

            if (this._method === 'adb') {
                this._address = config.address || null;
                this._pauseMedia = (config.pauseMedia === true);
                this._enabled = (config.enabled === true &&
                    this._address !== null);
            } else {
                this._host = config.host || null;
                this._port = Number.isInteger(config.port) ?
                    config.port : APP_DEFAULT_PORT;
                this._token = config.token || null;
                this._enabled = (config.enabled === true &&
                    this._host !== null && this._token !== null);
            }
        } catch (e) {
            // No (valid) config file; stay disabled
        }
    }

    _timeoutCancellable(seconds) {
        const cancellable = new Gio.Cancellable();

        GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, seconds, () => {
            cancellable.cancel();
            return GLib.SOURCE_REMOVE;
        });

        return cancellable;
    }

    async _adb(args) {
        const cancellable = this._timeoutCancellable(ADB_TIMEOUT);
        const proc = this._launcher.spawnv(['adb', ...args]);
        const [stdout] = await proc.communicate_utf8_async(null, cancellable);

        if (proc.get_exit_status() !== 0)
            throw new Error(`adb ${args.join(' ')}: ${stdout.trim()}`);

        return stdout.trim();
    }

    async _connect() {
        // Reconnecting is cheap/idempotent if already connected, and
        // necessary again if the TV rebooted or dropped off Wi-Fi.
        await this._adb(['connect', this._address]);
    }

    async _keyevent(code) {
        await this._adb([
            '-s', this._address,
            'shell', 'input', 'keyevent', `${code}`,
        ]);
    }

    /**
     * Read the TV's actual STREAM_MUSIC mute state, so we never toggle mute
     * blind: KEYCODE_VOLUME_MUTE is a toggle, so pressing it while the TV is
     * already muted for an unrelated reason would unmute it instead.
     *
     * @returns {boolean|null} true/false if known, null if it couldn't be read
     */
    async _isMuted() {
        const out = await this._adb(['-s', this._address, 'shell', 'dumpsys', 'audio']);
        const match = out.match(/-\s*STREAM_MUSIC:\s*\n\s*Muted:\s*(true|false)/);

        return match ? (match[1] === 'true') : null;
    }

    /**
     * Send one line to the companion app and require an "OK" reply. The app
     * decides for itself what to actually do and keeps track of what it
     * changed, so unlike the "adb" transport this is a stateless
     * fire-and-forget request as far as the PC side is concerned.
     *
     * @param {string} command - "CALL_START" or "CALL_END"
     */
    async _appSend(command) {
        const cancellable = this._timeoutCancellable(APP_TIMEOUT);
        // NetworkAddress (rather than InetSocketAddress.new_from_string)
        // so this also works if "host" is ever a hostname, not just an IP.
        const address = Gio.NetworkAddress.new(this._host, this._port);
        const client = new Gio.SocketClient({enable_proxy: false});
        const connection = await client.connect_async(address, cancellable);

        try {
            const output = connection.get_output_stream();
            const line = `${this._token} ${command}\n`;
            await output.write_all_async(
                new TextEncoder().encode(line),
                GLib.PRIORITY_DEFAULT, cancellable);

            const input = new Gio.DataInputStream({
                base_stream: connection.get_input_stream(),
            });
            const [reply] = await input.read_line_async(
                GLib.PRIORITY_DEFAULT, cancellable);

            if (reply !== 'OK')
                throw new Error(`companion app: ${reply}`);
        } finally {
            connection.close_async(GLib.PRIORITY_DEFAULT, null, () => {});
        }
    }

    /**
     * Queue an action so overlapping mute()/restore() calls (eg. 'ringing'
     * immediately followed by 'talking', or a very fast hang-up) are always
     * applied in order and never dropped.
     *
     * @param {Function} fn - An async function to run next
     */
    _enqueue(fn) {
        this._queue = this._queue.then(fn, fn);
        return this._queue;
    }

    /**
     * Mute the TV (and, in "adb" mode, optionally pause media). Safe to
     * call more than once in a row; eg. for 'ringing' then 'talking'.
     */
    muteVolume() {
        if (!this._enabled)
            return;

        if (this._method === 'app') {
            this._enqueue(() => this._appSend('CALL_START'))
                .catch(e => logError(e, 'GoogleTV.muteVolume'));
            return;
        }

        this._enqueue(async () => {
            await this._connect();

            if (!this._mutedByUs) {
                const muted = await this._isMuted();

                // Only take credit for muting it -- and so only restore it
                // later -- if it was actually us who flipped it.
                if (muted === false) {
                    await this._keyevent(KEYCODE_VOLUME_MUTE);
                    this._mutedByUs = true;
                } else if (muted === null) {
                    // Couldn't read state (older/different dumpsys format);
                    // fall back to an optimistic toggle.
                    await this._keyevent(KEYCODE_VOLUME_MUTE);
                    this._mutedByUs = true;
                }
            }

            if (this._pauseMedia && !this._pausedByUs) {
                await this._keyevent(KEYCODE_MEDIA_PAUSE);
                this._pausedByUs = true;
            }
        }).catch(e => logError(e, 'GoogleTV.muteVolume'));
    }

    /**
     * Restore the TV's volume (and, in "adb" mode, media playback) state,
     * but only the parts we actually changed in muteVolume().
     */
    restore() {
        if (!this._enabled)
            return;

        if (this._method === 'app') {
            this._enqueue(() => this._appSend('CALL_END'))
                .catch(e => logError(e, 'GoogleTV.restore'));
            return;
        }

        this._enqueue(async () => {
            if (this._mutedByUs) {
                await this._connect();

                const muted = await this._isMuted();

                if (muted !== false)
                    await this._keyevent(KEYCODE_VOLUME_MUTE);

                this._mutedByUs = false;
            }

            if (this._pausedByUs) {
                await this._keyevent(KEYCODE_MEDIA_PLAY);
                this._pausedByUs = false;
            }
        }).catch(e => logError(e, 'GoogleTV.restore'));
    }

    destroy() {
        this._launcher = null;
    }
}
