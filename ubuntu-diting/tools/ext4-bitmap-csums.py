#!/usr/bin/env python3
# ext4 bitmap checksums as they are on a block device or in an image,
# recomputed the way the kernel and e2fsprogs do: crc32c of the bitmap bytes
# alone, seeded with crc32c(uuid) (fs/ext4/balloc.c,
# ext4_block_bitmap_csum_verify; the group number is not mixed in).
#
# Read-only: the device is opened O_RDONLY, so this can run on a mounted
# root filesystem. A device in use can show a group wrong once in a while,
# when its bitmap changes between the descriptor and the bitmap being read;
# every group that looks wrong is read a second time.
#
#   ext4-bitmap-csums.py DEVICE_OR_IMAGE
#
# What it is for: the kernel's "EXT4-fs error … bad block bitmap checksum"
# says one block group's block bitmap is not what its descriptor's checksum
# says. This tells whether that is so on the disk, and for which groups:
# e2fsck -fn cannot be run on a mounted filesystem, and a clean image is
# not checked by the fsck of the boot. On 2026-11-28 it found one group,
# 79, wrong on a phone's root filesystem and none on the image it was
# flashed from.
#
# A bitmap that the group flags call uninitialized has no checksum by
# design (EXT4_BG_BLOCK_UNINIT, EXT4_BG_INODE_UNINIT) and is skipped.
import os, struct, sys, time

if len(sys.argv) != 2:
	sys.exit(__doc__)
fd = os.open(sys.argv[1], os.O_RDONLY)

def pread(off, n):
	return os.pread(fd, n, off)

sb = pread(1024, 1024)
u_blocks_lo, u_first_data_block, u_log_block = (struct.unpack_from("<I", sb, 4)[0],
	struct.unpack_from("<I", sb, 20)[0], struct.unpack_from("<I", sb, 24)[0])
blocks_per_group, clusters_per_group, inodes_per_group = struct.unpack_from("<3I", sb, 32)
feat_incompat, feat_ro_compat = struct.unpack_from("<2I", sb, 96)
uuid = sb[104:120]
blocks_hi = struct.unpack_from("<I", sb, 0x150)[0]
desc_size = struct.unpack_from("<H", sb, 0xFE)[0] or 32
blocksize = 1024 << u_log_block
blocks_count = u_blocks_lo | (blocks_hi << 32)
ngroups = (blocks_count - u_first_data_block + blocks_per_group - 1) // blocks_per_group

table = []
for i in range(256):
	c = i
	for _ in range(8):
		c = (c >> 1) ^ 0x82F63B78 if c & 1 else c >> 1
	table.append(c)
def crc32c(crc, data):
	for b in data:
		crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8)
	return crc
seed = crc32c(0xFFFFFFFF, uuid)
print(f"block size {blocksize}, {blocks_count} blocks, {ngroups} groups, desc size {desc_size}, "
	f"checksum type {sb[0x3ED]}, 64bit {'yes' if feat_incompat & 0x80 else 'no'}, "
	f"metadata_csum {'yes' if feat_ro_compat & 0x400 else 'no'}, seed {seed:#010x}", flush=True)

gdt = (u_first_data_block + 1) * blocksize
skipped = 0
def check(g, which):
	global skipped
	d = pread(gdt + g * desc_size, desc_size)
	if which == "block":
		lo_off, hi_off, c_lo, c_hi, n, uninit = 0x00, 0x20, 0x18, 0x38, clusters_per_group // 8, 0x2
	else:
		lo_off, hi_off, c_lo, c_hi, n, uninit = 0x04, 0x24, 0x1A, 0x3A, inodes_per_group // 8, 0x1
	flags = struct.unpack_from("<H", d, 0x12)[0]
	if flags & uninit:			# no checksum until the kernel sets the bitmap up
		skipped += 1
		return True, 0, 0, 0
	b = struct.unpack_from("<I", d, lo_off)[0]
	if desc_size >= 64:
		b |= struct.unpack_from("<I", d, hi_off)[0] << 32
	data = pread(b * blocksize, n)
	provided = struct.unpack_from("<H", d, c_lo)[0]
	if desc_size >= 64:
		provided |= struct.unpack_from("<H", d, c_hi)[0] << 16
	return crc32c(seed, data) == provided, provided, crc32c(seed, data), b

t0 = time.time()
bad = [(w, g) + check(g, w)[1:] for w in ("block", "inode") for g in range(ngroups) if not check(g, w)[0]]
print(f"{ngroups} groups: {skipped} bitmaps are uninitialized (no checksum by design); {len(bad)} look wrong on the first read ({time.time() - t0:.1f} s)", flush=True)
time.sleep(0.5)
still = []
for w, g, p, c, b in bad:
	ok, p, c, b = check(g, w)
	if not ok:
		still.append((w, g, p, c, b))
print(f"wrong on a second read too: {len(still)}")
for w, g, p, c, b in still[:20]:
	print(f"  {w} bitmap of group {g} (block {b}): stored {p:#010x}, computed {c:#010x}")
sys.exit(1 if still else 0)
