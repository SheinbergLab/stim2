#!/usr/bin/env python3
#
# pointer-barrier.py -- keep the mouse on the desktop of a dual-head stim2
# box. Run by start-stim2-dualhead.sh for the life of the X server.
#
# The two X screens sit side by side (stim RightOf desk in the ServerLayout,
# which the touch mapping relies on), so the mouse could leave the desktop's
# right edge onto :0.1, where stim2 hides the cursor: it seemed to vanish.
# This puts an XFixes pointer barrier along that edge. A barrier stops
# RELATIVE motion (a mouse) only: absolute devices such as the touchscreen
# are not constrained, so a touch still lands on the stim screen, and moving
# the mouse left from there brings it back. The barrier lives as long as
# this process's X connection.
#
# No packages beyond the X libraries: libX11 and libXfixes through ctypes.

import ctypes
import ctypes.util
import os
import sys

DISPLAY = os.environ.get("DESK_DISPLAY", ":0.0")


def log(msg):
    print(f"pointer-barrier: {msg}", file=sys.stderr, flush=True)


def load(name, soname):
    path = ctypes.util.find_library(name) or soname
    return ctypes.CDLL(path)


def main():
    x11 = load("X11", "libX11.so.6")
    xfixes = load("Xfixes", "libXfixes.so.3")

    x11.XOpenDisplay.restype = ctypes.c_void_p
    x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x11.XRootWindow.restype = ctypes.c_ulong
    x11.XRootWindow.argtypes = [ctypes.c_void_p, ctypes.c_int]
    x11.XDisplayWidth.argtypes = [ctypes.c_void_p, ctypes.c_int]
    x11.XDisplayHeight.argtypes = [ctypes.c_void_p, ctypes.c_int]
    x11.XScreenCount.argtypes = [ctypes.c_void_p]
    x11.XSync.argtypes = [ctypes.c_void_p, ctypes.c_int]
    x11.XNextEvent.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
    xfixes.XFixesQueryExtension.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int),
                                            ctypes.POINTER(ctypes.c_int)]
    xfixes.XFixesQueryVersion.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_int),
                                          ctypes.POINTER(ctypes.c_int)]
    xfixes.XFixesCreatePointerBarrier.restype = ctypes.c_ulong
    xfixes.XFixesCreatePointerBarrier.argtypes = [
        ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_int, ctypes.c_int,
        ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.c_int)]

    dpy = x11.XOpenDisplay(DISPLAY.encode())
    if not dpy:
        log(f"cannot open display {DISPLAY}")
        return 1
    if x11.XScreenCount(dpy) < 2:
        log("only one X screen: nothing to keep the mouse from")
        return 0

    ev, err = ctypes.c_int(), ctypes.c_int()
    if not xfixes.XFixesQueryExtension(dpy, ctypes.byref(ev), ctypes.byref(err)):
        log("the X server has no XFIXES extension")
        return 1
    # announces the library's version to the server; barriers need 5.0
    major, minor = ctypes.c_int(5), ctypes.c_int(0)
    xfixes.XFixesQueryVersion(dpy, ctypes.byref(major), ctypes.byref(minor))
    if major.value < 5:
        log(f"XFIXES {major.value}.{minor.value} has no pointer barriers")
        return 1

    # the desktop is screen 0; the stim screen is to its right
    w, h = x11.XDisplayWidth(dpy, 0), x11.XDisplayHeight(dpy, 0)
    root = x11.XRootWindow(dpy, 0)
    # directions 0: blocks motion both ways across the line x = w
    barrier = xfixes.XFixesCreatePointerBarrier(dpy, root, w, 0, w, h, 0, 0, None)
    x11.XSync(dpy, 0)          # an X error here exits through Xlib's handler
    log(f"barrier {barrier:#x} at x={w} on screen 0 ({w}x{h}): the mouse stays on the desktop")

    # Hold the connection (and so the barrier) until the X server goes; its
    # loss ends this process through Xlib's I/O error handler.
    event = ctypes.create_string_buffer(256)
    while True:
        x11.XNextEvent(dpy, event)


if __name__ == "__main__":
    sys.exit(main())
