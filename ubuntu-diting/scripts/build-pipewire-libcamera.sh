#!/bin/bash
# Build libspa-0.2-libcamera, PipeWire's camera plugin, against the libcamera
# this tree rebuilds (scripts/build-libcamera.sh: 0.7.1 of trixie-backports),
# as a local package that takes the archive's place.
#
# Debian 13's PipeWire (1.4.2) links its plugin to libcamera 0.4, and that is
# the plugin the image gets with the desktop: a program that reaches the
# camera through PipeWire (a browser's webcam page) would use the unpatched
# library, without the diting sensor helpers. The plugin as 1.4.2 has it
# does not compile against 0.7 - libcamera's API moved -; PipeWire rewrote
# it, and the rewrite in 1.4.9 is what trixie-backports' PipeWire builds with
# libcamera 0.7. So this builds the plugin of 1.4.9 (trixie-backports,
# pinned) against the spa headers of the PipeWire the image has (trixie's
# 1.4.2, pinned: the same 1.4 branch, so the interfaces are the same) and the
# libcamera-dev of output/debs/libcamera - with PipeWire's own meson, every
# other part switched off, and the one target. The package keeps the
# archive's name, its file and its strict tie to libspa-0.2-modules, at a
# version the archive's does not replace; device-xiaomi-diting pins it.
#
# Not the way of the whole source package: rebuilding PipeWire for arm64
# wants its fifty build dependencies and replaces every package of the audio
# stack; this replaces one file of one of them.
#
#   make pipewire-libcamera                   (needs `make libcamera` first, and sudo)
#
# What comes out, in output/debs/:
#   libspa-0.2-libcamera_<PipeWire's version>+diting1_arm64.deb
#       /usr/lib/aarch64-linux-gnu/spa-0.2/libcamera/libspa-libcamera.so
# The build log is output/logs/pipewire-libcamera-build.log.
#
# Built before from the same inputs, the package still there: not built
# again (the fingerprint cache, lib.sh).
#
# The steps in the chroot are written as they are, a quoted here-document each
# (in_chroot), into a file of the chroot and run from there with what they
# need as arguments: nothing of the quoting has to survive being one word of
# a command line.
. "$(dirname "$0")/lib.sh"

# The PipeWire the image has (trixie): its spa headers are what the plugin
# is built against, and the package is tied to that version's
# libspa-0.2-modules. Raise the suffix with every change here.
PIPEWIRE_VERSION="${PIPEWIRE_VERSION:-1.4.2-1}"
# The PipeWire the plugin's source is taken from (trixie-backports): 1.4.2's
# plugin does not compile against libcamera 0.7, 1.4.9's does.
PLUGIN_VERSION="${PIPEWIRE_LIBCAMERA_PLUGIN_VERSION:-1.4.9-1~bpo13+2}"
PKG=libspa-0.2-libcamera
VERSION="$PIPEWIRE_VERSION+diting2"
PATCH="$UD/packages/pipewire-libcamera/0001-libcamera-preferred-size.patch"
files=("debs/${PKG}_*_arm64.deb")

# what the plugin is compiled against: the headers of our libcamera-dev (the
# ls of what is not there fails, and with pipefail that would end the script
# without a word: the || true leaves the saying to the lines after)
dev="$(ls "$OUT"/debs/libcamera/libcamera-dev_*diting*_arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
[ -n "$dev" ] || die "no libcamera-dev in $OUT/debs/libcamera: run make libcamera first"
lib="$(ls "$OUT"/debs/libcamera/libcamera0.7_*diting*_arm64.deb 2>/dev/null | sort -V | tail -1 || true)"
[ -n "$lib" ] || die "no libcamera0.7 beside $dev"

key="$(cache_key "@$UD/scripts/build-pipewire-libcamera.sh" "@$PATCH" "@$dev" "@$lib" "$PIPEWIRE_VERSION" "$PLUGIN_VERSION" \
	"$(build_way cross)")"
if cache_ok "$PKG" "$key" "${files[@]}"; then
	log "$PKG: built $cache_date from these inputs; not built again (DITING_CACHE=0 builds it)"
	exit 0
fi
. "$(dirname "$0")/lib-buildd.sh"

buildd_setup cross
buildd_src
mkdir -p "$OUT/logs"
log_file="$OUT/logs/pipewire-libcamera-build.log"
: > "$log_file"
# what a step in the chroot says when it fails; its log has the rest
# (the grep may find nothing: that must not end the script before die speaks)
fail() { { grep -n -i "error" "$log_file" || true; } | head -12; tail -8 "$log_file"; die "$1 (log: $log_file)"; }
# in_chroot WHAT NAME [ARG...] <<'S': the script on standard input runs in the
# chroot with ARG as its parameters; WHAT says what failed when it does
in_chroot() {
	local what="$1" name="$2"
	shift 2
	sudo tee "$CH/build/$name.sh" > /dev/null
	inch sh -e "/build/$name.sh" "$@" < /dev/null >> "$log_file" 2>&1 || fail "$what"
}

sudo rm -rf "$CH/build/pw" "$CH/build/plugin" "$CH/build/lc" "$CH/build/pkg" "$CH/build/debs"
sudo mkdir -p "$CH/build/lc"
sudo cp "$dev" "$lib" "$CH/build/lc/"
sudo cp "$PATCH" "$CH/build/preferred-size.patch"
log "the libcamera the plugin is built against: $(basename "$dev")"

# our libcamera-dev and libcamera0.7 for the target, and the tools
in_chroot "the libcamera packages or the tools cannot be installed" tools <<'S'
apt-get -y -q install --no-install-recommends ./build/lc/*.deb meson ninja-build pkg-config patch
S

log "fetching PipeWire $PIPEWIRE_VERSION (the spa headers) and $PLUGIN_VERSION (the plugin)"
in_chroot "the pipewire sources cannot be fetched" fetch "$PIPEWIRE_VERSION" "$PLUGIN_VERSION" <<'S'
cd /build
apt-get source -q --download-only --only-source "pipewire=$1" "pipewire=$2"
S

# The tree is trixie's PipeWire with the plugin directory of $PLUGIN_VERSION in
# place of its own (Debian's own patches applied by dpkg-source); every feature
# feature option of PipeWire's meson is switched off but the four the plugin
# needs, read off meson_options.txt so that a renamed one cannot slip
# through (and the daemon's, which is not a feature); the
# flags are the ones dpkg-buildflags gives the target, as a package build
# uses them - meson ignores CFLAGS and the like for a machine that is not the
# host's, so they go in on the command line. One target: the plugin's library.
log "configuring PipeWire $PIPEWIRE_VERSION with only the libcamera plugin on"
cross_file=""
[ -z "$cross" ] || cross_file="$(cross_meson_file)"
in_chroot "the plugin does not build against libcamera" build "$PIPEWIRE_VERSION" "$PLUGIN_VERSION" "$cross_file" <<'S'
set -eu
pw="$1" plugin="$2" cross_file="$3"
cd /build
dpkg-source -x -q "pipewire_$pw.dsc" pw > /dev/null
dpkg-source -x -q "pipewire_$plugin.dsc" plugin > /dev/null
rm -rf pw/spa/plugins/libcamera
cp -a plugin/spa/plugins/libcamera pw/spa/plugins/libcamera
cd pw
patch -p1 < /build/preferred-size.patch
# the names of the feature options: an entry of meson_options.txt starts
# with option( and ends when its parentheses balance again
awk '
/^option\(/ { open = 1; o = 0; c = 0; buf = "" }
open {
	l = $0
	o += gsub(/\(/, "(", l)
	c += gsub(/\)/, ")", l)
	buf = buf l "\n"
	if (o == c) {
		if (buf ~ /type: *.feature./) {
			name = buf
			sub(/^option\(/, "", name)
			sub(/^[^a-z0-9_-]+/, "", name)
			sub(/[^a-z0-9_-].*/, "", name)
			print name
		}
		open = 0
	}
}' meson_options.txt > /build/pw-feature-options
echo "feature options: $(wc -l < /build/pw-feature-options)"
opts=""
keep=" spa-plugins support audioconvert libcamera "
for name in $(cat /build/pw-feature-options); do
	case " $keep " in
	*" $name "*) opts="$opts -D$name=enabled" ;;
	*) opts="$opts -D$name=disabled" ;;
	esac
done
echo "$opts" | tr ' ' '\n' | grep -c =disabled | sed 's/^/switched off: /'
# not a feature, an array: the daemon of PipeWire itself, which fetches a
# session manager with git when it is on. Not what is built here.
opts="$opts -Dsession-managers=disabled"
flags() { dpkg-architecture -a arm64 -c dpkg-buildflags --get "$1" 2>/dev/null; }
cflags="$(flags CFLAGS)" cppflags="$(flags CPPFLAGS)" cxxflags="$(flags CXXFLAGS)" ldflags="$(flags LDFLAGS)"
echo "CFLAGS=$cflags CPPFLAGS=$cppflags"
echo "CXXFLAGS=$cxxflags LDFLAGS=$ldflags"
# shellcheck disable=SC2086  # the options are words, one each
meson setup build --wrap-mode=nodownload ${cross_file:+--cross-file="$cross_file"} $opts \
	-Dc_args="$cflags $cppflags" -Dcpp_args="$cxxflags $cppflags" \
	-Dc_link_args="$ldflags" -Dcpp_link_args="$ldflags"
ninja -C build -j "$(nproc)" spa/plugins/libcamera/libspa-libcamera.so
S
so="$CH/build/pw/build/spa/plugins/libcamera/libspa-libcamera.so"

# what came out: for the target, needing our libcamera, with the plugin's entry point
arch="$(readelf -h "$so" | awk '/Machine:/{print $2}')"
[ "$arch" = AArch64 ] || die "the plugin is not an arm64 library: readelf says '$arch'"
needed="$(readelf -d "$so" | sed -n 's/.*NEEDED.*\[\(.*\)\]/\1/p' | tr '\n' ' ')"
case " $needed " in
*" libcamera.so.0.7 "*) ;;
*) die "the plugin does not need libcamera.so.0.7: it needs $needed" ;;
esac
case " $needed " in *" libcamera.so.0.4 "*) die "the plugin still needs libcamera.so.0.4: $needed" ;; esac
nm -D --defined-only "$so" | grep -q ' spa_handle_factory_enum$' ||
	die "the plugin does not export spa_handle_factory_enum, the spa plugins' entry point"
log "built: a $arch library needing $needed"

# It loads, and answers: a program that opens the library and asks for its
# first factory, run as the target runs it (under qemu-user where the build
# was cross, natively on arm64)
log "loading the plugin once"
in_chroot "the plugin does not load" load <<'S'
cd /build
cat > dltest.c <<'C'
#include <dlfcn.h>
#include <stdio.h>
#include <stdint.h>
/* enough of spa/support/plugin.h to read the factories' names: the version
 * is the first member of the struct, the name the second */
struct spa_handle_factory { uint32_t version; const char *name; };
int main(void)
{
	void *h = dlopen("/build/pw/build/spa/plugins/libcamera/libspa-libcamera.so", RTLD_NOW);
	if (!h) {
		printf("dlopen: %s\n", dlerror());
		return 1;
	}
	/* spa_handle_factory_enum(&factory, &index): 1 when there is a factory
	 * at *index (and *index moves on), 0 when there is no more */
	int (*enum_factory)(const struct spa_handle_factory **, uint32_t *) = dlsym(h, "spa_handle_factory_enum");
	if (!enum_factory) {
		printf("dlsym: %s\n", dlerror());
		return 1;
	}
	const struct spa_handle_factory *f = NULL;
	uint32_t index = 0;
	int n = 0;
	while (enum_factory(&f, &index) == 1) {
		printf("factory %u: %s\n", index - 1, f && f->name ? f->name : "(unnamed)");
		n++;
	}
	return n > 0 ? 0 : 1;
}
C
aarch64-linux-gnu-gcc -o dltest dltest.c
./dltest
S
log "$(tail -1 "$log_file")"

# the package: the archive's file, name and ties
log "packing"
in_chroot "the package cannot be made" pack "$PKG" "$VERSION" "$PIPEWIRE_VERSION" "$PLUGIN_VERSION" "$(basename "$dev")" <<'S'
set -eu
pkg="$1" version="$2" pw="$3" plugin="$4" dev="$5"
cd /build
p=/build/pkg
doc="$p/usr/share/doc/$pkg"
so="$p/usr/lib/aarch64-linux-gnu/spa-0.2/libcamera/libspa-libcamera.so"
mkdir -p "$p/DEBIAN" "${so%/*}" "$doc"
aarch64-linux-gnu-strip -o "$so" pw/build/spa/plugins/libcamera/libspa-libcamera.so
chmod 644 "$so"
cp plugin/debian/copyright "$doc/copyright"
cat > "$doc/SOURCE" <<F
pipewire $plugin (trixie-backports): spa/plugins/libcamera, the plugin
pipewire $pw (trixie): the spa headers it is built against, and debian/copyright
libcamera-dev $dev: what it is built against (scripts/build-libcamera.sh)
F
{
	echo "$pkg ($version) trixie; urgency=medium"
	echo
	echo "  * Built against the libcamera 0.7 this tree rebuilds, with the sensor"
	echo "    helpers for the diting cameras: the plugin of PipeWire 1.4.9, which"
	echo "    compiles against libcamera 0.7, on the spa headers of 1.4.2, the"
	echo "    PipeWire of trixie. The archive's package of this name needs"
	echo "    libcamera 0.4."
	echo
	echo " -- ubuntu-diting local build <ubuntu-diting@localhost>  $(date -R)"
} | gzip -9n > "$doc/changelog.Debian.gz"
mkdir -p /build/shl/debian
printf 'Source: pipewire\n\nPackage: %s\nArchitecture: arm64\n' "$pkg" > /build/shl/debian/control
deps="$(cd /build/shl && dpkg-shlibdeps -O "$so" | sed 's/^shlibs:Depends=//')"
[ -n "$deps" ]
cat > "$p/DEBIAN/control" <<C
Package: $pkg
Version: $version
Architecture: arm64
Maintainer: ubuntu-diting local build <ubuntu-diting@localhost>
Installed-Size: $(du -sk "$p" | cut -f1)
Depends: libspa-0.2-modules (= $pw), $deps
Breaks: pipewire-libcamera (<< 0.3.72-1~)
Replaces: pipewire-libcamera (<< 0.3.72-1~)
Provides: pipewire-libcamera
Section: video
Priority: optional
Multi-Arch: same
Homepage: https://pipewire.org/
Description: libraries for the PipeWire multimedia server - libcamera plugin
 PipeWire is a server and user space API to deal with multimedia
 pipelines. This includes:
 .
 - Making available sources of audio and video (such as from a capture devices
   or application provided streams) and multiplexing this with clients.
 - Accessing sources of audio and video for consumption.
 - Generating graphs for audio and video processing.
 .
 This package contains a plugin to make camera devices available to the
 PipeWire server.
 .
 Built here against the libcamera 0.7 this tree rebuilds, with the sensor
 helpers of the diting cameras: the plugin of PipeWire 1.4.9 on the spa
 headers of the PipeWire of trixie, 1.4.2. The archive's package of this
 name needs libcamera 0.4.
C
mkdir -p /build/debs
dpkg-deb --root-owner-group -Zxz --build "$p" "/build/debs/${pkg}_${version}_arm64.deb"
S

rm -f "$OUT"/debs/"$PKG"_*_arm64.deb
cp "$CH"/build/debs/"$PKG"_* "$OUT/debs/"
log "wrote $OUT/debs/${PKG}_${VERSION}_arm64.deb ($((SECONDS / 60))m $((SECONDS % 60))s)"
cache_put "$PKG" "$key" "${files[@]}"
