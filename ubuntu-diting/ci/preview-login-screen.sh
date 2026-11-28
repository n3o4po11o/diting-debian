#!/bin/bash
# The login screen without a phone: sddm's greeter, in its test mode, on a
# virtual X display, in a throwaway copy of the owner rootfs tree, with
# screenshots. For working on the theme (breeze-diting,
# packages/device-xiaomi-diting/sddm/) and looking at what changed.
#
# Runs inside the builder image, privileged, with the checkout read-only and a
# directory for the screenshots:
#
#   ssh mt8788-build 'mkdir -p ~/k50ultra/login-preview && sudo -n docker run --rm \
#     --name diting-d13-inspect --privileged --network=host \
#     -v $HOME/k50ultra/diting-ubuntu-debian13:/src:ro -v $HOME/k50ultra/login-preview:/work \
#     diting-builder:debian13 ubuntu-diting/ci/preview-login-screen.sh'
#
# Then ~/k50ultra/login-preview/shots/ holds, per theme, the first page, the
# login page after a tap in the middle, and the page after a tap on the
# keyboard button. The copy is an overlay over work/rootfs (nothing of the
# tree changes); Xvfb is installed into the copy; emulation makes it a few
# minutes. The greeter in test mode has no daemon behind it: it shows the
# users of the tree and logs nothing in.
#
# What it shows is the theme as the tree has it, at 1220x2712 and scaled 2 as
# on the phone (QT_SCREEN_SCALE_FACTORS): fonts and spacing, where the
# buttons are. It is software rendering, so no blur and no shadows of the
# compositor.
set -u
SRC="${SRC:-/src/ubuntu-diting}"                  # the checkout's ubuntu-diting, read-only
W="${WORK:-/work}"                                # writable: the overlay and the screenshots
tree="${ROOTFS_TREE:-$SRC/work/rootfs}"           # a rootfs tree with sddm and Plasma
out="$W/shots"; r="$W/copy"
patch_file="$SRC/packages/device-xiaomi-diting/sddm/breeze-diting.patch"

cleanup() {
	pkill -f "sddm-greeter-qt6 --test-mode" 2>/dev/null; pkill Xvfb 2>/dev/null; sleep 1
	umount "$r/dev/shm" "$r/dev" "$r/work" "$r/proc" 2>/dev/null; umount "$r" 2>/dev/null
}
trap cleanup EXIT
rm -rf "$W/upper" "$W/work-dir" "$out"; mkdir -p "$W/upper" "$W/work-dir" "$r" "$out"
mount -t overlay overlay -o "lowerdir=$tree,upperdir=$W/upper,workdir=$W/work-dir" "$r" || exit 1
mount -t proc proc "$r/proc"; mount --bind /dev "$r/dev"; mount -t tmpfs tmpfs "$r/dev/shm"
mkdir -p "$r/work"; mount --bind "$W" "$r/work"
rm -f "$r/etc/resolv.conf"; printf 'nameserver 1.1.1.1\nnameserver 9.9.9.9\n' >"$r/etc/resolv.conf"
echo "[$(date +%T)] Xvfb into the copy (emulated arm64)"
chroot "$r" apt-get update -qq 2>&1 | tail -2
chroot "$r" apt-get install -y -qq --no-install-recommends xvfb 2>&1 | tail -2

# breeze-diting: the breeze of the tree with the patch of the checkout, made
# the way build-rootfs.sh makes it
rm -rf "$r/usr/share/sddm/themes/breeze-diting"
cp -a "$r/usr/share/sddm/themes/breeze" "$r/usr/share/sddm/themes/breeze-diting"
(cd "$r/usr/share/sddm/themes/breeze-diting" && patch -p1 --fuzz=0) <"$patch_file" || exit 1

mkdir -p "$r/tmp/g"; chmod 700 "$r/tmp/g"
cat >"$r/tmp/g/shots.py" <<'PY'
# shots.py DISPLAY OUT.png [CLICK_X CLICK_Y WAIT_S OUT.png ...]: screenshots of
# the root window through libX11; between them clicks through XTest. A click
# at -1 -1 only waits.
import ctypes, ctypes.util, struct, sys, time, zlib
X = ctypes.CDLL(ctypes.util.find_library("X11") or "libX11.so.6")
T = ctypes.CDLL(ctypes.util.find_library("Xtst") or "libXtst.so.6")
X.XOpenDisplay.argtypes = [ctypes.c_char_p]; X.XOpenDisplay.restype = ctypes.c_void_p
X.XDefaultRootWindow.argtypes = [ctypes.c_void_p]; X.XDefaultRootWindow.restype = ctypes.c_ulong
X.XDisplayWidth.argtypes = [ctypes.c_void_p, ctypes.c_int]; X.XDisplayHeight.argtypes = [ctypes.c_void_p, ctypes.c_int]
X.XFlush.argtypes = [ctypes.c_void_p]
X.XGetImage.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_int, ctypes.c_uint, ctypes.c_uint, ctypes.c_ulong, ctypes.c_int]
X.XGetImage.restype = ctypes.c_void_p
T.XTestFakeMotionEvent.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_ulong]
T.XTestFakeButtonEvent.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_int, ctypes.c_ulong]
dpy = X.XOpenDisplay(sys.argv[1].encode())
if not dpy:
    sys.exit("cannot open the display")
w, h = X.XDisplayWidth(dpy, 0), X.XDisplayHeight(dpy, 0)
def shot(out):
    img = X.XGetImage(dpy, X.XDefaultRootWindow(dpy), 0, 0, w, h, ctypes.c_ulong(-1).value, 2)
    i32 = lambda off: ctypes.c_int32.from_address(img + off).value
    data, bpl = ctypes.c_int64.from_address(img + 16).value, i32(44)
    raw = ctypes.string_at(data, bpl * h)
    rows = [b"\x00" + bytes(b for x in range(0, w, 2) for b in (raw[y * bpl + x * 4 + 2], raw[y * bpl + x * 4 + 1], raw[y * bpl + x * 4])) for y in range(0, h, 2)]
    def chunk(t, b):
        return struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b) & 0xffffffff)
    open(out, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w // 2, len(rows), 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"".join(rows), 6)) + chunk(b"IEND", b""))
args = sys.argv[2:]
shot(args[0])
args = args[1:]
while args:
    cx, cy, wait, out = int(args[0]), int(args[1]), float(args[2]), args[3]
    if cx >= 0:
        T.XTestFakeMotionEvent(dpy, -1, cx, cy, 0); X.XFlush(dpy); time.sleep(0.3)
        T.XTestFakeButtonEvent(dpy, 1, 1, 0); T.XTestFakeButtonEvent(dpy, 1, 0, 60); X.XFlush(dpy)
    time.sleep(wait); shot(out)
    args = args[4:]
PY
echo "[$(date +%T)] Xvfb"
chroot "$r" env HOME=/tmp/g XDG_RUNTIME_DIR=/tmp/g Xvfb :7 -screen 0 1220x2712x24 -nolisten tcp >"$out/xvfb.log" 2>&1 &
sleep 6
for theme in breeze breeze-diting; do
	echo "[$(date +%T)] the greeter in test mode, with $theme"
	chroot "$r" env HOME=/tmp/g XDG_RUNTIME_DIR=/tmp/g DISPLAY=:7 QT_QPA_PLATFORM=xcb QT_QUICK_BACKEND=software QT_SCREEN_SCALE_FACTORS=2 \
		sddm-greeter-qt6 --test-mode --theme "/usr/share/sddm/themes/$theme" >"$out/$theme.log" 2>&1 &
	gp=$!
	# its window: up to four minutes under emulation
	for i in $(seq 1 48); do
		sleep 5
		[ "$(chroot "$r" env DISPLAY=:7 xwininfo -root -children 2>/dev/null | grep -c 'sddm-greeter-qt6.*1220x2712')" -gt 0 ] && break
		kill -0 $gp 2>/dev/null || { echo "the greeter exited: $(tail -3 "$out/$theme.log" | cut -c1-160)"; break; }
	done
	sleep 40					# the first frames, under emulation
	# the first page; a tap in the middle for the login page; then the
	# keyboard button, the first of the big buttons: (122, 1830) on 1220x2712
	chroot "$r" env HOME=/tmp/g python3 /tmp/g/shots.py :7 "$out/$theme-1-first.png" \
		610 1220 15 "$out/$theme-2-login.png" 122 1830 25 "$out/$theme-3-keyboard.png" 2>&1 | tail -3
	pkill -f "sddm-greeter-qt6 --test-mode" 2>/dev/null; kill $gp 2>/dev/null; sleep 3
done
echo "[$(date +%T)] done: $out"
