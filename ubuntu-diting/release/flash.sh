#!/bin/sh
# Flash Debian 13 (diting) images on Xiaomi 12T Pro / Redmi K50 Ultra via fastboot.
#
#   ./flash.sh [--yes]
#
# WARNING: Flashing overwrites userdata and erases all Android apps, data, and
# photos on the device. You are solely responsible for any data loss.
set -eu

cd "$(dirname "$0")"
for f in boot.img vendor_boot.img rootfs.img; do
	[ -f "$f" ] || { echo "missing $f (unpack/assemble the release first)"; exit 1; }
done
if [ -f SHA256SUMS ]; then
	echo "checking SHA256SUMS ..."
	if command -v sha256sum >/dev/null; then
		sha256sum -c --ignore-missing SHA256SUMS
	else
		shasum -a 256 -c SHA256SUMS 2>/dev/null | grep -v ': FAILED open'
	fi
fi
command -v fastboot >/dev/null || { echo "fastboot not found (install Android platform-tools)"; exit 1; }

product="$(fastboot getvar product 2>&1 | awk '/^product:/ { print $2 }')"
[ "$product" = diting ] || { echo "connected device reports product '$product', not 'diting'"; exit 1; }
unlocked="$(fastboot getvar unlocked 2>&1 | awk '/^unlocked:/ { print $2 }')"
[ "$unlocked" = yes ] || { echo "the bootloader is not unlocked"; exit 1; }
slot="$(fastboot getvar current-slot 2>&1 | awk '/^current-slot:/ { print $2 }')"
case "$slot" in a|b) ;; *) echo "cannot read the current slot ('$slot')"; exit 1 ;; esac

echo
echo "Xiaomi 12T Pro / Redmi K50 Ultra found, active slot: $slot"
echo "WARNING: This flashes boot_$slot, vendor_boot_$slot, erases dtbo_$slot, and"
echo "OVERWRITES userdata: all Android apps, data, and photos on the phone will be lost."
if [ "${1:-}" != --yes ]; then
	printf 'Type "yes" to continue: '
	read -r answer
	[ "$answer" = yes ] || { echo "aborted"; exit 1; }
fi

fastboot flash "boot_$slot" boot.img
fastboot flash "vendor_boot_$slot" vendor_boot.img
fastboot erase "dtbo_$slot"
fastboot flash userdata rootfs.img
fastboot reboot

echo
echo "Done. First boot extracts device firmware (~2 minutes) and reboots once."
echo "Default LUKS2 FDE passphrase: 147147"
echo "Default 'debian' user password: 147147"
echo "IMPORTANT: Change both passwords immediately after first boot!"
