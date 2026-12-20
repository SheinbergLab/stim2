#!/bin/sh
# install-dualhead.sh -- make an amd64 stim2 box (Debian trixie, X11) run
# two heads from one GPU: a desktop with a browser on one output, stim2
# alone and fullscreen on the other (docs/dualhead.md). Run as root, from a
# stim2 checkout or a copy of its tools/ directory:
#
#     sudo sh tools/dualhead/install-dualhead.sh [--desk OUTPUT] [--stim OUTPUT] [--desk-user USER]
#     sudo sh tools/dualhead/install-dualhead.sh --remove
#
# OUTPUT is the modesetting driver's name (HDMI-1, HDMI-2, DP-1); run with
# no options first to see the connected ones. Needs stim2 installed from
# its .deb (the stim user, the Xwrapper setting and stim2.service come from
# its postinst). USER is who runs the desktop: the box's developer, who
# edits and syncs ~/systems/ess. It defaults to whoever ran sudo, on the
# first run; later runs keep the one recorded. Installs:
#   - openbox, chromium, xterm and the X utilities the session uses
#   - tools/dualhead to /usr/local/stim2/tools/dualhead
#   - /etc/default/stim2-dualhead (kept if it exists; --desk, --stim and
#     --desk-user edit it)
#   - /etc/X11/xorg.conf.d/20-stim2-dualhead.conf, the two X screens,
#     rewritten from /etc/default/stim2-dualhead on every run
#   - /etc/systemd/system/stim2.service.d/dualhead.conf, which points the
#     packaged stim2.service at start-stim2-dualhead.sh (X server, touch
#     mapping and stim2, as the stim user)
#   - /etc/systemd/system/stim2-desk.service, the desktop on :0.0 as USER,
#     started and stopped with stim2.service; lingering on for USER, for
#     its runtime dir and session bus
# --remove takes the last three away and restarts stim2 as a one-head box.
set -e

HERE=$(cd "$(dirname "$0")" && pwd)
DEST=/usr/local/stim2/tools/dualhead
DEFAULTS=/etc/default/stim2-dualhead
XCONF=/etc/X11/xorg.conf.d/20-stim2-dualhead.conf
DROPIN=/etc/systemd/system/stim2.service.d/dualhead.conf
DESKUNIT=/etc/systemd/system/stim2-desk.service

usage() { echo "usage: $0 [--desk OUTPUT] [--stim OUTPUT] [--desk-user USER] | --remove"; exit 2; }

DESK='' STIM='' DESK_USER_ARG='' REMOVE=''
while [ $# -gt 0 ]; do
    case "$1" in
        --desk) [ $# -ge 2 ] || usage; DESK=$2; shift 2 ;;
        --stim) [ $# -ge 2 ] || usage; STIM=$2; shift 2 ;;
        --desk-user) [ $# -ge 2 ] || usage; DESK_USER_ARG=$2; shift 2 ;;
        --remove) REMOVE=1; shift ;;
        *) usage ;;
    esac
done

if [ "$(id -u)" != 0 ]; then echo "run as root (sudo)"; exit 1; fi

if [ -n "$REMOVE" ]; then
    systemctl disable --now stim2-desk.service 2>/dev/null || true
    rm -f "$XCONF" "$DROPIN" "$DESKUNIT"
    rmdir /etc/systemd/system/stim2.service.d 2>/dev/null || true
    systemctl daemon-reload
    systemctl restart stim2.service
    echo "dual-head removed; stim2 is back to one X screen ($DEFAULTS kept)"
    exit 0
fi

if [ ! -x /usr/local/stim2/stim2 ]; then echo "stim2 is not installed (/usr/local/stim2/stim2)"; exit 1; fi
if ! getent passwd stim >/dev/null; then echo "no stim user: reinstall the stim2 .deb"; exit 1; fi
if [ ! -f /etc/systemd/system/stim2.service ]; then echo "no stim2.service: reinstall the stim2 .deb"; exit 1; fi
if [ "$(dpkg --print-architecture)" != amd64 ]; then
    echo "dual-head is for amd64 boxes with Xorg (this is $(dpkg --print-architecture))"; exit 1
fi

# the GPU that drives the outputs: a PCI DRM card with connectors (on
# trixie simpledrm can hold card0 until i915 loads, hence the search)
GPU_CARD=
for c in /sys/class/drm/card[0-9]*; do
    case "$c" in *-*) continue ;; esac
    case "$(readlink -f "$c/device")" in */pci*) ;; *) continue ;; esac
    ls -d "$c"-* >/dev/null 2>&1 || continue
    GPU_CARD=$c; break
done
if [ -z "$GPU_CARD" ]; then echo "no PCI GPU with display outputs under /sys/class/drm"; exit 1; fi

# its outputs, in the modesetting driver's names (the kernel's HDMI-A-1
# is the driver's HDMI-1)
OUTPUTS=
echo "outputs on $(basename "$(readlink -f "$GPU_CARD/device")") ($(basename "$(readlink -f "$GPU_CARD/device/driver")")):"
for c in "$GPU_CARD"-*; do
    name=$(echo "${c#"$GPU_CARD"-}" | sed 's/^HDMI-[AB]-/HDMI-/')
    OUTPUTS="$OUTPUTS $name"
    printf '    %-8s %s\n' "$name" "$(cat "$c/status")"
done

# packages the session uses (chrt is util-linux, always there)
# (menu gives Openbox's right-click root menu its Debian entries)
echo "installing openbox, chromium, xterm and the X utilities"
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    openbox menu chromium xterm python3 x11-xserver-utils x11-utils xinput mesa-utils >/dev/null

# the tools
if [ "$HERE" != "$DEST" ]; then
    mkdir -p "$DEST"
    cp "$HERE"/install-dualhead.sh "$HERE"/start-stim2-dualhead.sh "$HERE"/start-desk.sh \
       "$HERE"/check-dualhead.sh "$HERE"/xorg-zaphod.conf.in "$HERE"/stim2-dualhead.conf \
       "$HERE"/stim2-desk.service.in "$HERE"/stim2-dualhead.default "$HERE"/pointer-barrier.py "$DEST"/
fi
chmod 755 "$DEST"/*.sh "$DEST"/*.py

# settings
SEEDED=''
if [ ! -f "$DEFAULTS" ]; then
    cp "$HERE/stim2-dualhead.default" "$DEFAULTS"; SEEDED=1
fi
# a file from before the desktop had a user of its own
if ! grep -q '^DESK_USER=' "$DEFAULTS"; then
    printf '\n# who runs the desktop (stim2-desk.service): the box'"'"'s developer\nDESK_USER=stim\n' >> "$DEFAULTS"
    SEEDED=1
fi
# first run: the desktop is whoever ran sudo, unless --desk-user says
if [ -z "$DESK_USER_ARG" ] && [ -n "$SEEDED" ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    DESK_USER_ARG=$SUDO_USER
fi
case "$DESK_USER_ARG" in
    *[!A-Za-z0-9._-]*) echo "bad user name '$DESK_USER_ARG'"; exit 1 ;;
esac
[ -n "$DESK" ] && sed -i "s/^DESK_OUTPUT=.*/DESK_OUTPUT=$DESK/" "$DEFAULTS"
[ -n "$STIM" ] && sed -i "s/^STIM_OUTPUT=.*/STIM_OUTPUT=$STIM/" "$DEFAULTS"
[ -n "$DESK_USER_ARG" ] && sed -i "s/^DESK_USER=.*/DESK_USER=$DESK_USER_ARG/" "$DEFAULTS"
DESK_OUTPUT='' STIM_OUTPUT='' GPU_BUSID='' DESK_USER=''
# shellcheck disable=SC1090
. "$DEFAULTS"

for o in "$DESK_OUTPUT" "$STIM_OUTPUT"; do
    case " $OUTPUTS " in
        *" $o "*) ;;
        *) echo "no output '$o' on this GPU: pick from the list above (--desk/--stim)"; exit 1 ;;
    esac
done
if [ "$DESK_OUTPUT" = "$STIM_OUTPUT" ]; then echo "--desk and --stim must be different outputs"; exit 1; fi
if ! getent passwd "$DESK_USER" >/dev/null; then echo "no user '$DESK_USER' for the desktop (--desk-user)"; exit 1; fi

if [ -z "$GPU_BUSID" ]; then
    slot=$(basename "$(readlink -f "$GPU_CARD/device")")     # 0000:00:02.0
    IFS=:. read -r dom bus dev fn <<EOF
$slot
EOF
    if [ "$dom" != 0000 ]; then echo "GPU $slot is in PCI domain $dom: set GPU_BUSID in $DEFAULTS"; exit 1; fi
    GPU_BUSID=$(printf 'PCI:%d:%d:%d' "0x$bus" "0x$dev" "0x$fn")
fi

# the two X screens
mkdir -p "$(dirname "$XCONF")"
sed -e "s/@DESK_OUTPUT@/$DESK_OUTPUT/g" -e "s/@STIM_OUTPUT@/$STIM_OUTPUT/g" \
    -e "s/@GPU_BUSID@/$GPU_BUSID/g" "$HERE/xorg-zaphod.conf.in" > "$XCONF"

# stim2.service runs the dual-head session
mkdir -p "$(dirname "$DROPIN")"
cp "$HERE/stim2-dualhead.conf" "$DROPIN"

# the desktop, as DESK_USER, riding with stim2.service
sed -e "s/@DESK_USER@/$DESK_USER/g" "$HERE/stim2-desk.service.in" > "$DESKUNIT"
loginctl enable-linger "$DESK_USER" 2>/dev/null || true
systemctl daemon-reload
systemctl enable stim2-desk.service >/dev/null 2>&1
# the mirror's display wants the same X server on vt1
systemctl disable --now stim2-mirror-display.service 2>/dev/null || true
systemctl enable stim2.service >/dev/null 2>&1
systemctl restart stim2.service
systemctl start stim2-desk.service

echo "desk $DESK_OUTPUT (:0.0) as $DESK_USER, stim $STIM_OUTPUT (:0.1), GPU $GPU_BUSID"
echo "check it: sh $DEST/check-dualhead.sh    logs: journalctl -fu stim2 -u stim2-desk"
