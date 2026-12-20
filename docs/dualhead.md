# Dual-head stim2 box (ZaphodHeads)

One Linux box, one GPU, two monitors: a small desktop with a browser
(ess_control.html) on one, stim2 alone and fullscreen on the other. Made
for development machines such as a MeLE Quieter4C (Intel N100, two HDMI
ports and USB-C DisplayPort) that run dserv and stim2 together.

Files: `tools/dualhead/`. Platform: amd64, Debian trixie, Xorg with the
`modesetting` driver, stim2 installed from its .deb.

## Why two X screens

The packaged `stim2.service` runs its own X server (`xinit … :0 vt1`)
with stim2 as its only client. Only one X server can drive a GPU's
outputs, so a desktop cannot run beside it as a second server.

A single X screen across both monitors (plain xrandr) would work, but the
stim monitor is then part of the desktop: windows, popups and
notifications can land on it, and the window manager can move stim2.
ZaphodHeads splits the one GPU into two X screens of the same server:

| Screen | Output | Runs |
|--------|--------|------|
| `:0.0` | `DESK_OUTPUT` | Openbox, Chromium and xterm, as the developer (`DESK_USER`), at normal priority |
| `:0.1` | `STIM_OUTPUT` | stim2 `-F`, nothing else (no window manager) |

No window can cross between X screens, so nothing reaches the stim monitor
and stim2 cannot be moved off it. stim2 needs no changes: `-F` goes
fullscreen on the only monitor `:0.1` has.

## Install

On a fresh Debian box, one command does everything: dserv, stim2, dlsh
and the two heads. It uses the registry's `deskrig` profile:

```
curl -sSL "https://dserv.net/setup?profile=deskrig&desk=DP-1&stim=HDMI-1" | bash -s -- --workgroup WG
```

`desk` is the desktop monitor's output and `stim` is stim2's. If you
don't know the output names yet, leave both out. The box is still set up,
with stim2 on one screen, and the end of the run lists the outputs and
the command to finish with. `--desk OUTPUT --stim OUTPUT` after `--` work
as well as the URL. A re-run without them keeps the outputs the box
already has, which are recorded in `/etc/dserv-agent/box.conf`. The
desktop runs as whoever ran the command (`--user USER` picks someone
else). The profile installs the stim2 package, which ships
`tools/dualhead`, and then runs the installer below with those outputs.
Retyping the box to another profile removes the dual-head setup again.

The installer can also be run by hand on a box that already has stim2:

```
sudo sh /usr/local/stim2/tools/dualhead/install-dualhead.sh            # lists the outputs
sudo sh /usr/local/stim2/tools/dualhead/install-dualhead.sh --desk HDMI-1 --stim HDMI-2 [--desk-user USER]
```

Names are the `modesetting` driver's (`HDMI-1`, `DP-1`), not the kernel's
(`HDMI-A-1`). The installer:

- installs openbox, menu, chromium, xterm, xinput, x11-utils,
  x11-xserver-utils and mesa-utils
- copies `tools/dualhead` to `/usr/local/stim2/tools/dualhead`
- seeds `/etc/default/stim2-dualhead` (outputs, touchscreen, desktop)
- writes `/etc/X11/xorg.conf.d/20-stim2-dualhead.conf` (the two screens)
- adds `/etc/systemd/system/stim2.service.d/dualhead.conf`, a drop-in
  that points the packaged unit at `start-stim2-dualhead.sh`
- writes `/etc/systemd/system/stim2-desk.service`, the desktop as
  `DESK_USER`, and turns on lingering for that user

The unit stays `stim2.service`, with its chrony wait, realtime scheduling
and restart policy, so `systemctl restart stim2` and the stim2 agent work
as on any box. Package upgrades replace the unit but not the drop-in.

To change the outputs or GPU, edit `/etc/default/stim2-dualhead` and run
the installer again. Other settings take effect at
`sudo systemctl restart stim2`. The stim screen's refresh rate is
`STIM2_REFRESH` in `/etc/default/stim2`. If the monitor can't do that
rate, stim2 runs at the rate the screen actually has.

To go back to one head: `sudo sh /usr/local/stim2/tools/dualhead/install-dualhead.sh --remove`.

## The session

Two units share the one X server.

`stim2.service` runs as the `stim` user at `SCHED_FIFO` 50. Its xinit
client, `start-stim2-dualhead.sh`:

1. Maps touchscreens onto the stim screen (below).
2. Sets the stim screen's refresh rate and runs stim2 on `:0.1`,
   restarting it if it exits. A stim2 exit leaves the desktop up;
   `systemctl restart stim2` restarts everything.

`stim2-desk.service` runs `start-desk.sh` as `DESK_USER`, at normal
scheduling. It waits for the X server, then starts `DESK_WM` and
`DESK_BROWSER DESK_URL` on `:0.0`. It is started and stopped with
`stim2.service`, and restarts if the window manager exits.

### Why the desktop has its own user

`DESK_USER` is the box's developer, the user who owns `~/systems/ess`.
The installer defaults it to whoever ran sudo on the first run.
Running the desktop as that user, not as `stim`, means:
- The browser profile, including the dserv.net login, lives in their home.
- A terminal on the desktop can edit their scripts and run git and
  `dservctl`.
- Files they create stay theirs.

Syncing from ess_control.html also keeps ownership right. dserv runs as
root and writes the files, but it gives each file the owner of its
directory (`ess::fix_file_ownership`), so the tree has to be owned by
`DESK_USER`, as the bootstrap's script sync leaves it.

The X server takes connections from any local user (xinit starts it
without an auth file), which is what lets the two users share it. That is
fine on a development box, but don't add untrusted accounts to it.

## Touchscreens

stim2 reads touch as mouse events, and X turns touchscreen input into
mouse events for it. With two X screens, X scales an absolute device to
the bounding box of both: desk on the left, stim `RightOf` it, tops
aligned. The session sets each touchscreen's
`Coordinate Transformation Matrix` to the stim part of that box:

```
[ Ws/(Wd+Ws)  0           Wd/(Wd+Ws) ]
[ 0           Hs/max(H)   0          ]
[ 0           0           1          ]
```

where `Wd` and `Ws` are the widths of the desk and stim screens, `Hs` is
the stim screen's height, and `max(H)` is the taller screen's height.
A touch then lands on `:0.1` wherever the mouse pointer is. Both screens
share one pointer, so a touch moves the desktop's cursor onto the stim
screen, where stim2 hides it.

By default every device udev marks `ID_INPUT_TOUCHSCREEN=1` is mapped. To
pick by name instead, set `TOUCH_DEVICE` in `/etc/default/stim2-dualhead`
(one `xinput list` name per line). A touchscreen plugged in later is
mapped within about 3 s. The journal says what was mapped:
`journalctl -u stim2 | grep touch`.

## The mouse stays on the desktop

The screens are side by side, so a mouse pushed past the desktop's right
edge would cross onto the stim screen, where stim2 hides the cursor, and
seem to vanish. `pointer-barrier.py` holds an XFixes pointer barrier on
that edge for the life of the session. It is the mechanism desktops use
for edge resistance and hot corners. A barrier stops relative motion (a
mouse) but not absolute input, so a touch still lands on the stim screen.
After a touch, the shared cursor is on the stim screen; moving the mouse
left brings it back.

The helper is a few lines of Python calling libX11 and libXfixes through
ctypes, so it needs nothing compiled. Turn it off with `POINTER_BARRIER=0`
in `/etc/default/stim2-dualhead`. To check it is up:
`journalctl -u stim2 | grep pointer-barrier`.

## Day-one checks

The `modesetting` driver is rarely run with ZaphodHeads, so check it on
the hardware before relying on it:

```
sh /usr/local/stim2/tools/dualhead/check-dualhead.sh
```

1. **Both screens render on the GPU.** `:0.1` must report the Intel GPU
   (Mesa's `iris` driver), not `llvmpipe`. If it shows `llvmpipe`, this
   setup is not usable on this box; remove it and fall back to labwc
   (see `labwc/`, which already maps a touchscreen to one output).
2. **Each screen has only its own output**, at the expected mode and rate.
3. **Touch:** the touchscreen shows a non-identity matrix. Then touch the
   stim monitor's corners with the mouse pointer parked on the desktop,
   and check that the touches land in stim2 (its mouse/touch handlers,
   or `overlay set touch -show 1` in a mirror).

Also look at stim2's swap timing in the journal (`journalctl -u stim2`).
Each X screen has its own CRTC, so stim2's swaps should sync to the stim
monitor alone.

## From a blank box: the MeLE Quieter4C

The first box set up this way (2026-12-20): a MeLE Quieter4C (Intel
N100, 8 GB, 115 GB eMMC, Realtek RTL8111 Ethernet with no hardware PTP
timestamps). Desk monitor: a 15.6" 1920x1080 on `DP-1`. Stim monitor:
a 7" 1024x600 panel on `HDMI-1` with a `yldzkj USB2IIC_CTP_CONTROL` USB
touchscreen. The kernel lists four outputs (`DP-1`, `HDMI-A-1..3`)
for two physical HDMI ports and one USB-C port, so plug in both monitors
and let the installer show which output each one is on.

1. **Debian 13 netinst**, at the box. Leave the root password empty, so
   sudo is set up for the first user. Under software selection, keep only
   "SSH server" and "standard system utilities": no desktop, because the
   session brings its own. If the installer reports missing `iwlwifi`
   files, answer No. The wired network needs no firmware, and the
   installed system gets `firmware-iwlwifi` anyway.
2. **Access from the Mac:** `ssh-copy-id -i ~/.ssh/id_ed25519.pub HOST`.
   Pass `-i`: without it ssh-copy-id sends the newest `.pub` file in
   `~/.ssh`, which may not be the key ssh offers.
3. **Updates:** `sudo apt-get update && sudo apt-get full-upgrade`.
4. **dserv, stim2, dlsh and the two heads.** On a new box, do steps 4
   and 5 with one command, the `deskrig` profile (see Install):
   ```
   curl -sSL "https://dserv.net/setup?profile=deskrig&desk=DP-1&stim=HDMI-1" | bash -s -- --workgroup brown-sheinberg --scripts
   ```
   The MeLE predates that profile, so it was set up in two steps, first as
   an in-cage box (that profile leaves `stim2.service` enabled, which the
   drop-in needs; `dev` disables it):
   ```
   curl -sSL "https://dserv.net/setup?profile=incage" | bash -s -- --workgroup brown-sheinberg --scripts
   ```
   Agents before the unzip fix skip the script sync on a minimal install.
   `sudo apt install unzip`, then re-run with `--scripts-only`.
5. **The two heads**, from a stim2 checkout copied to the box:
   ```
   sudo sed -i 's/^STIM2_REFRESH=.*/STIM2_REFRESH=60/' /etc/default/stim2
   sudo sh dualhead/install-dualhead.sh --desk DP-1 --stim HDMI-1   # desktop as you
   sh /usr/local/stim2/tools/dualhead/check-dualhead.sh
   ```
   A box set up this way can still be moved to the profile:
   `curl -sSL "https://dserv.net/setup?profile=deskrig" | bash` keeps
   the outputs from `/etc/default/stim2-dualhead` and records them in
   box.conf. Re-running the `incage` profile leaves a hand-made dual-head
   alone.

6. **dservctl** for the developer: copy `~/.dservctl` (registry,
   workgroup, user) from your other machine. Run it from inside a system,
   since `dservctl diff` and `sync` default to the current directory:
   `cd ~/systems/ess/prf && dservctl diff prf`. Check that the whole tree
   is yours with `find ~/systems ! -user $USER`, which should print
   nothing. A script sync cut short (on the MeLE, a TLS read error from
   curl) can leave files root-owned until it is run again.

Result: both screens render on the GPU (`Mesa Intel(R) Graphics (ADL-N)`,
glamor on both), stim2 and Xorg at `SCHED_FIFO` (stim2 as `stim`),
Openbox and Chromium at `SCHED_OTHER` as the developer, and the
touchscreen mapped to
`0.347826 0 0.652174 0 0.555556 0 0 0 1`.

## Limits

- Both heads share one GPU. A busy ess_control.html (canvases, video) can
  still cost stim2 frames. This setup isolates windows, not GPU time.
- If the desktop monitor is unplugged at start, Xorg still creates `:0.0`
  at a fallback size, and the touch matrix is computed from that size.
  Restart stim2 after plugging it in.
- Fine for development. A rig whose timing matters should keep stim2 on a
  box of its own, as office-stim does.
