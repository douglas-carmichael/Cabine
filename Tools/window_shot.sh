#!/bin/sh
#
# Photographs one of the app's real windows: the 3D view, the glass and all.
#
#     Tools/window_shot.sh <output.png> <seconds> <largest|smallest> <--ui-snapshot options...>
#
#     Tools/window_shot.sh out/window-driving.png 4 largest --ui-phase driving --ui-delay 9 -line 21
#     Tools/window_shot.sh out/systems-window.png 3 smallest --ui-phase systems --ui-section traction --ui-delay 8
#
# `Cabine --ui-snapshot out.png --ui-screen` does the same from inside the app, and is the simpler way from a
# terminal on the Mac itself. Started straight from some shells, though, the app opens no window and that
# command waits for ever: it has been seen with an agent working in the background, the Mac unlocked. This
# script opens the Release build through LaunchServices instead, so that it comes to the front like an app
# opened from the Finder, has it hold the state asked for, takes the picture from outside with
# `screencapture`, and waits for the app to quit by itself. (Opened that way the app could not take the
# picture itself without being given the Screen Recording permission, which is why the script does.)
#
#   <seconds>            how long after the window appears the picture is taken
#   <largest|smallest>   which of the app's windows: the main one is the largest, Train Systems the smallest
#   the rest             what `--ui-snapshot` takes (docs/developer-tools.md); give a `--ui-delay` a few seconds
#                        longer than <seconds>, so that the state is still showing
#
# The app pauses a service when it stops being the active application, so the picture is kept only if the
# app was still in front when it was taken; otherwise the script tries again, up to three times. The shell
# it runs in needs the Screen Recording permission (System Settings ▸ Privacy & Security), and the Mac must
# be unlocked.

set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
app="${APPDIR:-$root/build/DerivedData/Build/Products/Release/Cabine.app}"
if [ $# -lt 3 ]; then
    echo "usage: $0 <output.png> <seconds> <largest|smallest> <--ui-snapshot options...>" >&2
    exit 64
fi
out="$1"; settle="$2"; which="$3"; shift 3
[ -d "$app" ] || { echo "no app at $app: build the Release configuration first" >&2; exit 1; }

# Prints "<window number> <width> <height>" for each ordinary window the process has on the screen, then
# "front <pid>" for the process whose window is in front. It asks CoreGraphics directly: a tool that became
# an application itself in order to ask could take the focus from the app.
windows() {
    python3 - "$1" <<'PY'
import ctypes
import ctypes.util
import sys

cg = ctypes.cdll.LoadLibrary(ctypes.util.find_library("CoreGraphics"))
cf = ctypes.cdll.LoadLibrary(ctypes.util.find_library("CoreFoundation"))
cg.CGWindowListCopyWindowInfo.restype = ctypes.c_void_p
cg.CGWindowListCopyWindowInfo.argtypes = [ctypes.c_uint32, ctypes.c_uint32]
cf.CFArrayGetCount.restype = ctypes.c_long
cf.CFArrayGetCount.argtypes = [ctypes.c_void_p]
cf.CFArrayGetValueAtIndex.restype = ctypes.c_void_p
cf.CFArrayGetValueAtIndex.argtypes = [ctypes.c_void_p, ctypes.c_long]
cf.CFDictionaryGetValue.restype = ctypes.c_void_p
cf.CFDictionaryGetValue.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
cf.CFStringCreateWithCString.restype = ctypes.c_void_p
cf.CFStringCreateWithCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]
cf.CFNumberGetValue.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]


def key(name):
    return cf.CFStringCreateWithCString(None, name.encode(), 0x08000100)      # UTF-8


def number(dictionary, name):
    value = cf.CFDictionaryGetValue(dictionary, key(name))
    out = ctypes.c_double()
    cf.CFNumberGetValue(value, 13, ctypes.byref(out))                         # kCFNumberDoubleType
    return out.value


pid = int(sys.argv[1])
listed = cg.CGWindowListCopyWindowInfo(1 | 16, 0)        # on screen only, without the desktop's own
front = None
for i in range(cf.CFArrayGetCount(listed)):
    window = cf.CFArrayGetValueAtIndex(listed, i)
    if number(window, "kCGWindowLayer") != 0:
        continue
    owner = int(number(window, "kCGWindowOwnerPID"))
    if front is None:
        front = owner                                    # the list runs from the front to the back
    if owner != pid:
        continue
    bounds = cf.CFDictionaryGetValue(window, key("kCGWindowBounds"))
    width, height = number(bounds, "Width"), number(bounds, "Height")
    if width >= 200 and height >= 200:
        print(int(number(window, "kCGWindowNumber")), int(width), int(height))
print("front", front)
PY
}

for attempt in 1 2 3; do
    sleep 2.5                       # let the focus settle after whatever quit last
    before=" $(pgrep -f "$app/Contents/MacOS/Cabine" | tr '\n' ' ')"
    open -n -a "$app" --args --ui-snapshot "$out.unused.png" "$@"
    pid=""
    for i in $(seq 1 40); do
        for p in $(pgrep -f "$app/Contents/MacOS/Cabine"); do
            case "$before" in *" $p "*) ;; *) pid=$p ;; esac
        done
        [ -n "$pid" ] && [ -n "$(windows "$pid" | grep -v front)" ] && break
        sleep 0.5
    done
    [ -n "$pid" ] || { echo "the app did not start" >&2; exit 1; }
    sleep "$settle"
    state="$(windows "$pid")"
    front="$(echo "$state" | grep front | cut -d' ' -f2)"
    if [ "$which" = smallest ]; then order=n; else order=nr; fi
    number="$(echo "$state" | grep -v front | sort -k2,2$order | head -1 | cut -d' ' -f1)"
    code=1
    [ -n "$number" ] && { screencapture -x -o -l "$number" "$out"; code=$?; }
    # The app writes its own picture when its delay is up, and quits.
    for i in $(seq 1 80); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    kill -0 "$pid" 2>/dev/null && kill "$pid"
    rm -f "$out.unused.png"
    if [ "$code" = 0 ] && [ "$front" = "$pid" ]; then
        echo "wrote $out"
        exit 0
    fi
    echo "attempt $attempt: the app was not in front, or its window could not be photographed" >&2
done
exit 1
