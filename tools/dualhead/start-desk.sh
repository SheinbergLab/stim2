#!/bin/bash
#
# The desktop of a dual-head stim2 box: a window manager and a browser on
# :0.0, run by stim2-desk.service as DESK_USER -- the box's developer, not
# the stim user, so the browser profile (and its dserv.net login), a
# terminal, git and dservctl are theirs, and files they edit in
# ~/systems/ess stay theirs. The X server and stim2 itself (on :0.1) are
# stim2.service's, as the stim user.
#
# Settings: /etc/default/stim2-dualhead.

DESK_WM=openbox
DESK_BROWSER="chromium --no-first-run --password-store=basic --start-fullscreen --hide-crash-restore-bubble"
DESK_URL=http://localhost:2565/ess_control.html
[ -r /etc/default/stim2-dualhead ] && . /etc/default/stim2-dualhead

export DISPLAY=:0.0

# the user's runtime dir and session bus, there because the installer
# enables lingering for DESK_USER (the browser warns without them)
rt=/run/user/$(id -u)
if [ -d "$rt" ]; then
    export XDG_RUNTIME_DIR=$rt
    [ -S "$rt/bus" ] && export DBUS_SESSION_BUS_ADDRESS=unix:path=$rt/bus
fi

# stim2.service starts the X server; wait up to 30 s for it
for _ in $(seq 60); do
    xdpyinfo >/dev/null 2>&1 && break
    sleep 0.5
done
if ! xdpyinfo >/dev/null 2>&1; then
    echo "start-desk: no X server on $DISPLAY" >&2
    exit 1
fi

wm=
if [ -n "$DESK_WM" ]; then
    $DESK_WM &
    wm=$!
    sleep 1
fi
if [ -n "$DESK_BROWSER" ] && [ -n "$DESK_URL" ]; then
    # At boot dserv may not be serving yet, and a browser that gets there
    # first shows "can't connect". Wait up to 90 s for the page, then open
    # it regardless.
    if command -v curl >/dev/null; then
        for _ in $(seq 45); do
            curl -sf -o /dev/null --max-time 2 "$DESK_URL" && break
            sleep 2
        done
    fi
    # shellcheck disable=SC2086  # DESK_BROWSER is a command and its flags
    $DESK_BROWSER "$DESK_URL" >/dev/null 2>&1 &
fi

# The unit lives as long as the window manager (or, with none, the
# browser): quitting it restarts the desktop.
if [ -n "$wm" ]; then wait "$wm"; else wait; fi
