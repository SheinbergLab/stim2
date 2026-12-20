# stim2
A cross platform system for visual stimulus presentation

## Quick start (macOS, Apple Silicon)

The macOS build is a self-contained, signed and notarized app — no Homebrew or
other dependencies required.

1. Download the latest `stim2-<version>-Darwin.dmg` from the
   [releases page](https://github.com/SheinbergLab/stim2/releases/latest).
2. Open the `.dmg` and drag **stim2** to **Applications**.
3. Launch stim2 (the first launch may take a moment while macOS verifies it).
4. With stim2 running, open
   [http://localhost:4613/stim2-dev.html](http://localhost:4613/stim2-dev.html)
   in a browser to browse and run the built-in examples. A Tcl terminal for
   driving the program directly is at [http://localhost:4613/](http://localhost:4613/).

The app bundles its own copy of the `dlsh` Tcl package library (`dlsh.zip`), so
it runs standalone. If a shared copy is installed at `/usr/local/dlsh/dlsh.zip`,
stim2 uses that instead, so labs can update the package library without
reinstalling the app. To use another copy (a test build, say), set
`$DLSH_ZIP` to the zip file or `$DLSH_LIBRARY` to the directory holding
`dlsh.zip`, as for the `dlsh` interpreter; `$DLSH_ZIP` wins if both are set.

## Design

stim2 is an OpenGL/GLES based program for showing graphics objects. It uses GLFW to open and initialize its display. The core role of the main program is to provide containers (graphics lists). These objects are created using "stimdlls", which define a large variety of graphics objects:

* metagroups
* polygons
* images
* motionpatches
* text
* svg objects
* user defined shaders with uniform controls
* spine2d animations
* video
* box2d worlds
* tilemap game environments

Examples of these are demonstrated through the stim2 development page, which is hosted by stim2 at [stim2-dev](http://localhost:4613/stim2-dev.html) and a terminal for interacting with the program is accessible at [terminal](http://localhost:4613/).

The system allows mixing and matching of objects in a single frame, and supports animation.

The system achieves frame accurate timing by running in C++, but configuration and frame callbacks are programming in Tcl, which provides high level access to the underlying graphics objects.

Extensive library support for numerical processing, curve and image creation, and physics computations are made available through the extensive dlsh/tcl packages that are available within any stim2 script.

## Coordinate System

The program uses degrees visual angle as its core coordinate system (up and right positive). This of course depends on the size of the display **and** the distance to the display. These can be set using the following commands

```
screen_set ScreenWidthCm     10
screen_set ScreenHeightCm     6
screen_set DistanceToMonitor 25
```

and to have these take effect

```
screen_config
```

For real experiment systems, it is of course essential to get these numbers correct. For development systems, where the stim2 window might not be full screen, you would want to simulate settings that would be most like your target system.

## Command Line Arguments

| Option | Long Form | Description | Default |
|--------|-----------|-------------|---------|
| `-v` | `--verbose` | Enable verbose output (renderer info, video mode) | off |
| `-b` | `--borderless` | Create borderless window | off |
| `-w` | `--width` | Window width in pixels | 580 |
| `-h` | `--height` | Window height in pixels | 340 |
| `-x` | `--xpos` | Window X position | 10 |
| `-y` | `--ypos` | Window Y position | 10 |
| `-r` | `--refresh` | Display refresh rate (Hz) | monitor default |
| `-t` | `--timer` | Timer interval (ms) | — |
| `-F` | `--fullscreen` | Run in fullscreen mode | off |
| `-f` | `--file` | Tcl startup script to source | none |
| | `--port-base` | First listener port N: command port N, dataserver N+1, message port N+2, websocket console N+3 | 4610 |
| | `--mirror` | `"HOST ?options?"`: run as a live mirror of the rig whose dserv is HOST (see below) | off |
| | `--headless` | No window: render offscreen (Linux, via EGL), for replays and frame sinks | off |
| | `--help` | Print help message | |

### Examples

```bash
# Run fullscreen on primary monitor
stim2 -F

# Windowed 800x600 at position (100, 100)
stim2 -w 800 -h 600 -x 100 -y 100

# Borderless window with startup script
stim2 -b -f experiment.tcl

# Verbose mode for debugging
stim2 -v -F

# A development build beside a running stim2: listens on 5610-5613
# (message port 5612, console at http://localhost:5613/)
stim2 --port-base 5610 -w 400 -h 300
```

## Per-machine settings

A rig's own settings live in files the package never overwrites:

| What | Where | Read by |
|------|-------|---------|
| Screen size (cm), viewing distance | `/usr/local/stim2/local/monitor.tcl` (or `~/.config/stim2/monitor.tcl`) | stim2 itself, via `linux.cfg`/`stim2.cfg` (`local/` on Linux only; `~/.config/stim2/` everywhere) |
| Refresh rate, X11 rigs (amd64) | `/etc/default/stim2`: `STIM2_REFRESH`, optional `STIM2_OUTPUT` | `start-stim2.sh` (xrandr, `-r`) |
| Refresh rate, Weston kiosk boards (i.MX95) | `/etc/xdg/weston/stim2-kiosk.ini`: `[output]` `mode=` | Weston |

The refresh rate is kept out of `monitor.tcl` because it has to be set
before stim2 opens its window. Cage-based arm64 boards have no rate
setting and use the monitor's preferred mode. The postinst creates
`/etc/default/stim2` and `stim2-kiosk.ini` on first install;
`monitor.tcl` you copy from `local/monitor.tcl.EXAMPLE`:

```tcl
# Monitor-specific settings
screen_set ScreenWidthCm       52.0
screen_set ScreenHeightCm      32.5
screen_set DistanceToMonitor   57.0
```

Restart the service after editing any of them (`sudo systemctl restart stim2`).

## Startup configuration files

The default install includes a startup config file that:

1. Loads shared library plugins from `<exe_dir>/stimdlls/`
2. Sources system-wide scripts from `<exe_dir>/local/` (Linux only)
3. Sources user scripts from `~/.config/stim2/`
4. Calls `screen_config` to apply display settings

## Message port, ACK1 reply header and `stimClock`

Remote clients (ESS on dserv, `stimctrl`) drive stim2 over the framed
message port, TCP 4612 by default (`--port-base` + 2): each request and
reply is a 4-byte big-endian length followed by the payload. Two optional
prefixes on a command:

* `!` -- reply only after the next swap (unchanged behaviour).
* `@` -- prepend a timing header to the reply:
  `ACK1 <ticks_dequeue> <ticks_done> <swapcount> <flipwall_us>\n<result>`.
  The tick stamps are stim2's internal clock (`1000.0 * glfwGetTime()`,
  ms since stim2 started, `%.3f`), `swapcount` the swap counter, and
  `flipwall_us` the CLOCK_REALTIME time of the flip that released a `@!`
  reply (0 for a non-swap reply, -1 when the swapsync strategy cannot time
  flips). `@!` applies both. `stimAckHeader` returns 1 on a stim2 that
  honours `@`, so a client can probe for it.

`stimClock` relates the two clocks: it returns `<ticks_ms> <wall_us>
<span_us>`, the tick clock and CLOCK_REALTIME (integer microseconds) read
back to back. The wall clock is read, then the tick clock, then the wall
clock again; `wall_us` is the midpoint of the two wall reads and `span_us`
their difference, i.e. the error bound of the pairing. One sample per
connection, or per data file, lets analysis put every tick stamp in the
header (and anything else stim2 reports in ticks) on the wall timeline
with `wall = wall_us + (tick - ticks_ms) * 1000`. The tick clock is
monotonic while the realtime clock is slewed by NTP/PTP, so resample
occasionally rather than relying on one offset for a whole session.
`stimClock` works as a plain command, as an `@` command, and inside a
startup script.

## Live mirror and replay

A rig's display can be followed, frame for frame, by a second stim2
anywhere on the network, while the session runs:

```bash
stim2 --port-base 5610 -w 960 -h 540 --mirror 192.168.88.40
```

or `stimMirror HOST` in a running stim2, or from the imgui panel
(right-click, "Mirror a rig", which lists the dservs mDNS finds).

The rig's stim2 does not know it is mirrored, and no pixels cross the
network. It publishes to dserv the facts that determine what it drew: the
loaded script and libraries, the stimulus data group, each command ESS
sent with the swap it was applied at (the `@` ACK header above), and one
small record per swap, `stim/frame`, with the flip time, the clock the
frame was evaluated at and running counts of the commands and datapoints
applied. The mirror subscribes to those, and to the eye and touch
datapoints the rig never sees. From the next trial boundary it sets its
stim2 up the way `configure_stim` did, puts it in step mode on the rig's
clock, and re-executes the rig's inputs: each frame record says exactly
which commands and datapoints preceded that frame, and one `stepFrame`
evaluates it at the instant the rig did. The same scripts on the same
inputs at the same stimulus time give the same frame, so the mirror is a
deterministic replay a few milliseconds behind rather than a video. It
draws the live gaze over the frame the subject saw, computes every rig
frame even on a slower display and shows only the newest, and costs the
rig one lock-free ring write per swap. Measured on a 60 Hz mirror of a
120 Hz rig: 15 ms from the rig's flip to the mirror's present at p50,
with no frames dropped.

The driver is a Tcl script, `tools/mirror/mirror.tcl`, that runs either
as a `dlsh` process beside any stim2 or embedded in a thread of the
mirror's own stim2 (`--mirror`). The same frame-locked core replays
recorded sessions offline, into a window or a movie (`tools/replay`), and
a `--headless` stim2 renders without a display for that. See
[docs/mirror.md](docs/mirror.md), [docs/replay.md](docs/replay.md),
[docs/stim-frame.md](docs/stim-frame.md) and
[docs/headless.md](docs/headless.md).

## Gaze-contingent displays

`gazewin` passes every frame through one full-screen shader that knows
where the eye is: a window around gaze, a scotoma at it, a dimmed or
blurred periphery (uniform, or graded with eccentricity), or a custom
shader. It runs after the stim's scene, so it works over any display
without changing the stim, and repaints a static display when the gaze
moves. Off by default, at the cost of a flag test.
See [docs/gazewin.md](docs/gazewin.md). It is a loadable module on
stim2's post-pass chain ([docs/postpass.md](docs/postpass.md)), where
other full-screen passes plug in the same way.

`shaderpass` runs any fragment shader over the finished scene on the same
chain: noise, a colour matrix (swizzle, invert, grey), or your own, alone
or combined with the gaze window in either order.
See [docs/shaderpass.md](docs/shaderpass.md).

`tlock` draws the CRS T-Lock packet into one row of each frame, so a
Display++ (or a Bits#) drives its trigger output from its own frame
timing: a hardware edge for measuring the delay from the flip to the
monitor and from the monitor to the light.
See [docs/tlock.md](docs/tlock.md).

`photopatch` draws a square in a corner that changes between dark and
light on chosen frames (those carrying a matching swap tag, every frame,
or on command), for a photodiode taped over it: the light edge that dserv's
`photo` processor times, paired with the frame that caused it. Off by
default and at every script load.
See [docs/photopatch.md](docs/photopatch.md).

## Dual-head development box

One Linux box can run a desktop (with a browser on ess_control.html) on
one monitor and stim2 alone, fullscreen, on the other. The GPU is split
into two X screens (ZaphodHeads), so no window can reach the stim monitor
and a touchscreen is confined to it. A drop-in reuses the packaged
`stim2.service`. See [docs/dualhead.md](docs/dualhead.md).

## Linux Systemd Service

For dedicated stimulus presentation systems (e.g., Raspberry Pi, embedded Linux), stim2 can run as a systemd service using [Cage](https://github.com/cage-kiosk/cage) as a minimal Wayland compositor.

### Service File

Install the service file to `/etc/systemd/system/stim2.service`:

```ini
[Unit]
Description=Stim2 Stimulus Presentation

[Service]
Type=simple
Environment=XDG_RUNTIME_DIR=/tmp
ExecStart=/usr/bin/cage -- /usr/local/stim2/stim2 -F -f /usr/local/stim2/config/linux.cfg
Restart=always
RestartSec=5
CPUSchedulingPolicy=fifo
CPUSchedulingPriority=50

[Install]
WantedBy=multi-user.target
```

### Installation

```bash
# Copy service file
sudo cp /usr/local/stim2/systemd/stim2.service /etc/systemd/system/

# Reload systemd and enable service
sudo systemctl daemon-reload
sudo systemctl enable stim2.service

# Start/stop/restart
sudo systemctl start stim2
sudo systemctl stop stim2
sudo systemctl restart stim2

# Check status and logs
sudo systemctl status stim2
journalctl -u stim2 -f
```

### Key Settings

| Setting | Value | Purpose |
|---------|-------|---------|
| `CPUSchedulingPolicy=fifo` | FIFO | Real-time scheduling for consistent frame timing |
| `CPUSchedulingPriority=50` | 50 | Elevated priority (1-99 range) |
| `Restart=always` | — | Auto-restart on crash or exit |
| `RestartSec=5` | 5s | Delay before restart |

### Prerequisites

- **Cage**: Minimal Wayland compositor (`sudo apt install cage`)
- **stim2** installed to `/usr/local/stim2/`
- Configuration file at `/usr/local/stim2/config/linux.cfg`

Adjust paths in `ExecStart` to match your installation.
