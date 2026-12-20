#!/bin/bash
#
# xinit client for a dual-head stim2 box: stim2.service with the
# dualhead.conf drop-in (install-dualhead.sh). The X server has two
# screens from one GPU (ZaphodHeads, /etc/X11/xorg.conf.d/20-stim2-dualhead.conf):
#
#   :0.0  the desktop: a window manager and a browser, at normal priority
#   :0.1  stim2 alone, fullscreen, restarted here if it exits
#
# and any touchscreen is confined to the stim screen. Settings:
# /etc/default/stim2-dualhead, plus STIM2_REFRESH from /etc/default/stim2.

STIM2_REFRESH=120
[ -r /etc/default/stim2 ] && . /etc/default/stim2

TOUCH_DEVICE=
DESK_WM=openbox
DESK_BROWSER="chromium --no-first-run"
DESK_URL=http://localhost:2565/ess_control.html
[ -r /etc/default/stim2-dualhead ] && . /etc/default/stim2-dualhead

DESK=:0.0
STIM=:0.1

log() { echo "start-stim2-dualhead: $*" >&2; }

# The unit runs xinit, and so everything started here, at SCHED_FIFO 50.
# That is right for stim2 (and the X server), wrong for a browser: the
# desktop drops to normal scheduling.
normal() { chrt --other 0 "$@"; }

sleep 1

# -- the desktop -------------------------------------------------------------

if [ -n "$DESK_WM" ]; then
    DISPLAY=$DESK normal $DESK_WM &
fi
if [ -n "$DESK_BROWSER" ] && [ -n "$DESK_URL" ]; then
    # shellcheck disable=SC2086  # DESK_BROWSER is a command and its flags
    DISPLAY=$DESK normal $DESK_BROWSER "$DESK_URL" >/dev/null 2>&1 &
fi

# -- touchscreens onto the stim screen ----------------------------------------
#
# X scales an absolute device to the bounding box of BOTH screens, laid out
# as in the ServerLayout: desk at the left, stim RightOf it, tops aligned.
# The Coordinate Transformation Matrix squeezes the device into the stim
# part of that box, so a touch lands on :0.1 wherever the mouse pointer is.

screen_size() {    # screen_size N -> WxH of :0.N
    xdpyinfo -display :0 2>/dev/null \
        | awk -v s="screen #$1:" 'index($0, s) { f = 1 } f && /dimensions:/ { print $2; exit }'
}

touch_matrix() {
    awk -v d="$(screen_size 0)" -v s="$(screen_size 1)" 'BEGIN {
        if (split(d, a, "x") != 2 || split(s, b, "x") != 2) exit 1
        w = a[1] + b[1]; h = (a[2] > b[2]) ? a[2] : b[2]
        printf "%.6f 0 %.6f 0 %.6f 0 0 0 1\n", b[1] / w, a[1] / w, b[2] / h
    }'
}

is_touch() {       # is_touch XINPUT_ID
    local id=$1 props name node
    props=$(xinput list-props "$id" 2>/dev/null) || return 1
    case "$props" in *"Coordinate Transformation Matrix"*) ;; *) return 1 ;; esac
    if [ -n "$TOUCH_DEVICE" ]; then
        name=$(xinput list --name-only "$id" 2>/dev/null)
        printf '%s\n' "$TOUCH_DEVICE" | grep -qxF -- "$name"
        return
    fi
    node=$(printf '%s\n' "$props" | sed -n 's/.*Device Node ([0-9]*):[[:space:]]*"\(.*\)".*/\1/p')
    [ -n "$node" ] && udevadm info --query=property --name="$node" 2>/dev/null \
        | grep -qx 'ID_INPUT_TOUCHSCREEN=1'
}

map_touch() {      # runs for the life of the session; rescans on hotplug
    local ids last='' id m
    while :; do
        ids=$(DISPLAY=:0 xinput list --id-only 2>/dev/null | sort -n | tr '\n' ' ')
        if [ -n "$ids" ] && [ "$ids" != "$last" ]; then
            if m=$(touch_matrix); then
                for id in $ids; do
                    DISPLAY=:0 is_touch "$id" || continue
                    # shellcheck disable=SC2086  # $m is nine numbers
                    if DISPLAY=:0 xinput set-prop "$id" "Coordinate Transformation Matrix" $m; then
                        log "touch: '$(DISPLAY=:0 xinput list --name-only "$id")' (id $id) -> stim screen [$m]"
                    fi
                done
                last=$ids
            else
                log "touch: could not read the screen sizes; retrying"
            fi
        fi
        sleep 3
    done
}

( chrt --other --pid 0 "$BASHPID"; map_touch ) &

# -- stim2 on its own screen --------------------------------------------------

if ! DISPLAY=$STIM xrandr --rate "$STIM2_REFRESH"; then
    log "xrandr could not set ${STIM2_REFRESH} Hz on the stim screen"
fi
RATE=$(DISPLAY=$STIM xrandr | awk '/\*/ { for (i = 2; i <= NF; i++) if ($i ~ /\*/) { gsub(/[*+]/, "", $i); printf "%d", $i + 0.5; exit } }')
log "stim screen at ${RATE:-?} Hz"

# Respawned here rather than by systemd, so a stim2 exit leaves the desktop
# (and the browser) up. `systemctl restart stim2` still restarts it all.
while :; do
    DISPLAY=$STIM /usr/local/stim2/stim2 -F -r "${RATE:-60}" -f /usr/local/stim2/config/linux.cfg
    log "stim2 exited ($?); restarting"
    sleep 2
done
