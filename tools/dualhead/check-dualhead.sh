#!/bin/sh
# check-dualhead.sh -- the day-one checks for a dual-head stim2 box, run on
# the box while stim2.service is up (any local user can reach the xinit
# server; if not, run it as `sudo -u stim sh check-dualhead.sh`):
#
#   1. both X screens render on the GPU, not on llvmpipe (software)
#   2. each screen has only its own output, at the expected mode and rate
#   3. touchscreens carry the matrix that confines them to the stim screen
#
# It prints what it finds and exits 1 if check 1 fails.

fail=0

echo "== renderer per screen"
for s in 0 1; do
    r=$(glxinfo -B -display :0.$s 2>/dev/null | sed -n 's/^OpenGL renderer string: //p' | head -1)
    case "$r" in
        "") echo "  :0.$s  no GLX answer (is stim2.service running?)"; fail=1 ;;
        *llvmpipe*|*softpipe*) echo "  :0.$s  $r   <-- SOFTWARE: ZaphodHeads is not accelerated here"; fail=1 ;;
        *) echo "  :0.$s  $r" ;;
    esac
done

echo "== outputs per screen"
for s in 0 1; do
    echo "  :0.$s"
    xrandr -display :0.$s 2>/dev/null | awk '/ connected/ { print "    " $0 } /\*/ { print "      " $0 }'
done

DISPLAY=:0; export DISPLAY
echo "== pointer devices (CTM other than identity = mapped to the stim screen)"
for id in $(xinput list --id-only 2>/dev/null); do
    m=$(xinput list-props "$id" 2>/dev/null \
        | sed -n 's/.*Coordinate Transformation Matrix ([0-9]*):[[:space:]]*//p')
    [ -n "$m" ] || continue
    case "$m" in
        "1.000000, 0.000000, 0.000000, 0.000000, 1.000000, 0.000000, 0.000000, 0.000000, 1.000000") tag= ;;
        *) tag="   <-- stim screen" ;;
    esac
    printf '  %3s  %-40s %s%s\n' "$id" "$(xinput list --name-only "$id")" "$m" "$tag"
done

echo "== stim2"
pgrep -a -x stim2 || echo "  not running"

exit $fail
