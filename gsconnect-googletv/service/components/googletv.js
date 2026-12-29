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


/**
 * A small controller that mutes/restores a Google TV (or other Android TV
 * device) over ADB. Used by the Telephony plugin to silence (and optionally
 * pause) the TV while the phone is ringing or in a call.
 *
 * Configuration lives in `~/.config/gsconnect/googletv.json` (see
 * config.example.json in this project for a template):
 *
 *     {
 *       "enabled": true,
 *       "address": "192.168.1.50:39965",
 *       "pauseMedia": true
 *     }
 *
 * `address` is the TV's "Wireless debugging" IP:port, found in
 * Settings > System > Developer options > Wireless debugging on the TV.
 * That port can change after the TV reboots or rejoins Wi-Fi; if muting
 * stops working, check the TV's Wireless debugging screen for a new port
 * and update this file (no restart of GSConnect's extension files needed,
 * just reconnect: see scripts/check-tv-status.sh in this project).
 *
 * Pairing (`adb pair <ip>:<pairing-port> <code>`) only has to be done once;
 * ADB remembers it on this computer.
 */
export default class GoogleTV {
    constructor() {
        this._muted = false;
        this._paused = false;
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
        this._address = null;
        this._pauseMedia = false;

        try {
            const file = Gio.File.new_for_path(CONFIG_PATH);
            const [, contents] = file.load_contents(null);
            const config = JSON.parse(new TextDecoder().decode(contents));

            this._address = config.address || null;
            this._pauseMedia = (config.pauseMedia === true);
            this._enabled = (config.enabled === true && this._address !== null);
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

    async _keyevent(code) {
        // Reconnecting is cheap/idempotent if already connected, and
        // necessary again if the TV rebooted or dropped off Wi-Fi.
        await this._adb(['connect', this._address]);
        await this._adb([
            '-s', this._address,
            'shell', 'input', 'keyevent', `${code}`,
        ]);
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
     * Mute the TV (and optionally pause media), if not already done by us.
     * Safe to call more than once in a row; eg. for 'ringing' then 'talking'.
     */
    muteVolume() {
        if (!this._enabled)
            return;

        if (!this._muted) {
            this._muted = true;
            this._enqueue(() => this._keyevent(KEYCODE_VOLUME_MUTE))
                .catch(e => debug(e, 'GoogleTV'));
        }

        if (this._pauseMedia && !this._paused) {
            this._paused = true;
            this._enqueue(() => this._keyevent(KEYCODE_MEDIA_PAUSE))
                .catch(e => debug(e, 'GoogleTV'));
        }
    }

    /**
     * Restore the TV's volume and media playback state, if we were the one
     * who muted/paused it.
     */
    restore() {
        if (!this._enabled)
            return;

        if (this._muted) {
            this._muted = false;
            this._enqueue(() => this._keyevent(KEYCODE_VOLUME_MUTE))
                .catch(e => debug(e, 'GoogleTV'));
        }

        if (this._paused) {
            this._paused = false;
            this._enqueue(() => this._keyevent(KEYCODE_MEDIA_PLAY))
                .catch(e => debug(e, 'GoogleTV'));
        }
    }

    destroy() {
        this._launcher = null;
    }
}
