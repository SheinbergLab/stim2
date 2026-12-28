# stim2 tests

Self-checking scripts that run inside a real stim2. Each prints `OK` /
`FAIL` lines and a summary, then exits non-zero on any failure (stim2's
`exit` honours its status).

    stim2 -w 640 -h 480 -f /abs/path/to/tests/test_frame_grab.tcl
    stim2 -w 600 -h 600 -f /abs/path/to/tests/test_dynlist_numeric.tcl
    stim2 --headless -w 320 -h 180 --port-base 5610 -f /abs/path/to/tests/test_headless_step.tcl

`-f` needs an absolute path.

| test | covers |
|---|---|
| `test_frame_grab.tcl` | `frameGrab` (pixels, row order, `-rect`, `-alpha`, dlsh conversion) and `afterFrames` (exact swap counts on a static display; display messages are not delayed) |
| `test_headless_step.tcl` | headless rendering, step mode and the frame sink (see `docs/headless.md`): the offscreen display's exact size, `stepMode` / `stepClock` / `stepFrame` arguments and clock rules, a held redraw then dynamic updates drawn at the stepped times, the flip time, a square moved by the clock alone found where its stepped time puts it in every frame the sink wrote, and `frameGrab` agreeing with the sink. `test_frame_grab.tcl` also passes headless |
| `test_dynlist_numeric.tcl` | every numeric dynlist type through the modules that read coordinate, id and pixel lists |
| `test_ack_header.tcl` | the `@` reply-header prefix on the message port (`ACK1 <dequeue> <done> <swapcount> <flipwall_us>\n<result>`), `@!` after-swap stamps, `stimAckHeader` probe, that plain and `!` commands are unchanged, and `stimClock` (`<ticks_ms> <wall_us> <span_us>`: tick lies between the surrounding `@` stamps, wall within 1 s of the client's clock, span small) |
| `test_frame_log.tcl` | the per-swap frame record (`stimFrameLog host ?0|1?`, dserv datapoint `stim/frame`, see `docs/stim-frame.md`): stands in for dserv on a free port, decodes the 128-byte `>` frames, checks ordering and units of the seven fields, stop/restart, status counts, and that a dead sink only costs dropped records. With the gazewin module loaded, also the gaze window's `stim/gazewin` record: the frame's swapcount and flip, the sample's stamp and position, a fixed point, and none once the pass is off |
| `test_late_draw.tcl` | the `stimLateDraw` command (opt-in draw-late scheduler, see `docs/late-draw.md`): status dict shape, argument errors, that enabling is refused naming the strategy where there are no flip timestamps (Mac/glfinish) and accepted on a rig with them (then a dynamic group animates without misses and `@!` acks still follow a swap) |
| `test_gazewin.tcl` | the gaze-contingent pass (`gazewin`, see `docs/gazewin.md`): argument errors, window and scotoma by `gazewin point`, mask colour and alpha, soft edge, lost gaze (mask / show), samples by `gazewin datapoint` (base64 floats, plain numbers, NaN), the background as the mask, a blank display, uniform and eccentricity-graded (`-falloff`) blur, a custom shader file and its uniforms, a `-- Downsample` filter and the levels remade when it changes, shaders that fail to build, and that after `gazewin reset` a frame is byte-identical to one from before the pass was on. Headless or windowed |
| `test_gazewin_step.tcl` | `gazewin` under step mode, as a mirror and a replay render run it: `frameRepaint` draws the pass again at the newest sample, with an overlay up and without one, and a sample's age for `-hold` is on the stepped stim clock, not wall time. Headless |
| `test_shaderpass.tcl` | `shaderpass` (a fragment shader as a post pass, see `docs/shaderpass.md`) and stim2's post-pass chain with two passes (`docs/postpass.md`): argument errors, an inline swizzle, the shipped colour matrix and noise shaders, a uniform change shown by `frameRepaint`, shaders that fail to build, noise repeating at the same stim time, `gazewin` and a shaderpass chained in either order on a frame and on a repaint, and `postpass reset` deleting the passes. Headless |
| `test_photopatch.tcl` | the photodiode patch (`photopatch`, see `docs/photopatch.md`): argument errors, the square in its corner in the dark or light colour with nothing else on the frame changed, marked mode (a swap tag flips it, two on one frame flip it once), manual mode and `flip`, toggle mode, the other corners, an inset and colours, a square too big for the frame, `frameRepaint` under gazewin showing the last level again without flipping, `off` leaving the scene untouched, and `postpass reset`. Headless or windowed. Marked mode with `!` commands (a `!` frame flips it, a plain one does not, a `!` that draws nothing gets no frame, one change per swap, manual ignores them) is `test_photopatch_acks.tcl`, a client |
| `test_tlock.tcl` | the CRS T-Lock trigger pass (`tlock`, see `docs/tlock.md`): argument errors, the packet's layout, that the row drawn is the packet byte for byte and the rest of the frame is untouched, a pulse on one frame, on two and until stopped, the idle packet after each, toggle mode (the level changing on every frame, under a pulse, and put back low by `toggle 0` and by `off`), a moved row, a packet too wide for the frame, `tlock off` leaving the device idle, and `postpass reset`. Headless or windowed. The encoder alone is checked against Psychtoolbox's by `tests/tlock_packet_check.cpp` (`ctest --test-dir build -R tlock`) |
| `test_shader_fragment_only.tcl` | the shader module's default vertex shader: a shader file with no `-- Vertex` section and a `shaderBuildInline` with an empty vertex source draw the object's quad where the matrices put it, with `texcoord` across it and the file's `-- Uniforms` default set; a file with its own Vertex section still uses it; a bad fragment and a missing file are still refused. Also the shader search path: add (no duplicates), prepend, remove, clear and set on the user's list, the system directory of shipped shaders surviving all of them, a user directory overriding a shipped shader by name, and shaders read from two directories in turn. Headless |
| `test_motionpatch.tcl` | the random-dot patch (`motionpatch`): the first redraw's dots, speed units with the patch or its metagroup scaled, the first step at the display's refresh, mean lifetime, `motionpatch_resampleCoherence` keeping the exact count, `motionpatch_dotSeed` repeating a pattern, `motionpatch_tickUs`, a mask mode with no texture, the colours of `samplermaskmode` 3, a rotated strip mask, noise direction, and deletion. Headless, with `-r 120`; `MOTIONPATCH_LIB` tests a build other than the installed one |
| `test_stimess.tcl` | the `stimess` package (`modules/stimess-1.3.tm`, see `docs/stimess.md`): `stim::bind` / `get` / `count` / event handlers / error counting / `unbind_all` / `bindings_json`, with stim2's `::dsCmds` dispatch imitated and the qpcs procs stubbed |

Six tests are exceptions and run from plain `tclsh`. `test_ack_header.tcl`,
`test_frame_log.tcl`, `test_late_draw.tcl` and `test_photopatch_acks.tcl`
are clients against an
already running stim2 (default `localhost 4612`; the frame-log test's fake
dserv listens on 127.0.0.1, so that stim2 must be local). To test a build
beside a live stim2, start it with `--port-base 5610` and pass port 5612:

    tclsh tests/test_ack_header.tcl ?host? ?port?
    tclsh tests/test_frame_log.tcl ?host? ?port?
    tclsh tests/test_late_draw.tcl ?host? ?port?
    tclsh tests/test_photopatch_acks.tcl ?host? ?port?
    tclsh tests/test_gazewin_client.tcl ?host? ?msgport? ?dsport?

`test_gazewin_client.tcl` also stands in for dserv on the datapoint port
(port base + 1): samples decoded in C, a static display repainted for
them at most once per frame, the stale-sample wake-up, the latency record,
and `gazewin reset` stopping it all.

The `gazewin` and `shaderpass` tests need those two stimdlls (built in
`stimdlls/`, and loaded by `stim2.cfg` with the others); between them they also cover
stim2's post-pass seam (`docs/postpass.md`).

The draw-late scheduler's arithmetic has a display-free unit check built
with stim2 (`tests/latedraw_check.cpp`):

    ctest --test-dir build -R latedraw

`test_stimess.tcl` needs neither stim2 nor dserv:

    tclsh tests/test_stimess.tcl

To check what a scene draws, chain steps with `afterFrames n script` and
read frames with `frameGrab script`, which gets `w h pixels swapcount`
(RGBA bytes, rows top-down). For pixel maths in dlsh:

    dl_local px [dl_clist]; dl_fromString $pixels $px
    dl_local v [dl_uint $px]     ;# 0..255
