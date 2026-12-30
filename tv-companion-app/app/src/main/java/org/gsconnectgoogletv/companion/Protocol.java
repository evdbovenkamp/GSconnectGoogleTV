package org.gsconnectgoogletv.companion;

/**
 * Shared constants for the tiny local protocol between GSConnect (on the PC)
 * and this app's MuteService (on the TV).
 *
 * A client connects over plain TCP on the local network and sends exactly
 * one line: "<token> <COMMAND>\n". The server replies with one line, "OK\n"
 * or "ERR <reason>\n", then closes the connection.
 *
 * Only two commands exist on purpose: all the "what should actually change"
 * logic (was it already muted? is anything playing?) lives here on the TV,
 * not on the PC, so it can be answered with the real AudioManager state
 * instead of guessing.
 */
final class Protocol {
    static final int PORT = 58712;

    static final String COMMAND_CALL_START = "CALL_START";
    static final String COMMAND_CALL_END = "CALL_END";

    static final String REPLY_OK = "OK";

    /** Maximum bytes read from a client before giving up. */
    static final int MAX_LINE_LENGTH = 256;

    /** Socket read timeout, so a stalled client can't tie up the server. */
    static final int SOCKET_TIMEOUT_MS = 5000;

    private Protocol() {
    }
}
