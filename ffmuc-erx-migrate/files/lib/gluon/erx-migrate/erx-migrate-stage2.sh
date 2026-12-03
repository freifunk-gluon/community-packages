#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
#
# erx-migrate-stage2.sh - the writer. Runs from the RAM root after stage 1 has
# torn the system down. Past the first flash write there is no way back except
# the restore of the old kernel and boot index described below.
#
# Derived from neanderfunk-erx-migrate (AGPL-3.0, https://github.com/Neanderfunk/packages),
# which reimplements ubnt_erx_stage2.sh from https://github.com/darkxst/erx-migration
# (MIT, Copyright (c) 2024 Tim L, see LICENSE.darkxst-MIT).
# The order of the writes is taken over - "improving" it here breaks devices.
#
# Additions of the Neanderfunk package:
#  * the kernel is read back and compared, the boot index is set only after that
#    ("mtd write" skips bad blocks and would silently cut the kernel);
#  * the configuration is carried over (the template loses it).
# Additions in this port:
#  * every abort before the first flash write ends in a reboot, never in a
#    hang in the RAM root (reboot_now never returns);
#  * the old kernel and the original boot index are saved to RAM before the
#    first write and restored if anything fails before the first UBI volume is
#    removed (the old rootfs is untouched until then);
#  * the whole kernel length is compared, not only full 4 KiB blocks;
#  * the image is read from the tar (no unpacked rootfs copy in RAM); the
#    rootfs write is checked, retried once and read back.

# shellcheck source=/dev/null
. /lib/functions.sh
include /lib/upgrade

# shellcheck disable=SC2034
CI_KERNPART="none"          # the kernel is written by hand here

tar_file="$IMAGE"
board_dir="$( (tar tf "$tar_file" | grep -m1 '^sysupgrade-.*/$') 2>/dev/null)"
board_dir="${board_dir%/}"

EMPTY_MD5=d41d8cd98f00b204e9800998ecf8427e
NULL_MD5=93b885adfe0da089cdf634904fd59f71   # md5 of 0x00
ONE_MD5=55a54008ad1ba589aa210d2629c1df41    # md5 of 0x01
KERNEL_FILE="/tmp/erx-kernel.bin"
OLD_K1="/tmp/old-kernel1.bin"
OLD_K2="/tmp/old-kernel2.bin"
OLD_K="/tmp/old-kernel.bin"
OLD_KERNEL_VALID=0
ORIG_FLAG=""

# Never returns: if reboot -f and sysrq both fail, wait here instead of
# letting a caller continue after an "abort" decision.
reboot_now() {
	sync
	umount -a 2>/dev/null
	while : ; do
		reboot -f
		sleep 5
		echo b 2>/dev/null > /proc/sysrq-trigger
		sleep 60
	done
}

# Abort without flash changes (or with the old kernel restored): the old
# system is intact, so reboot into it instead of hanging in the RAM root.
abort_safe() {
	echo "ABORT, rebooting into the old system: $*" >&2
	reboot_now
}

# Abort after flash was changed and could not be repaired. The node probably
# needs serial/TFTP recovery; reboot anyway so that it does not just hang.
abort_broken() {
	echo "ABORT, flash is in an inconsistent state, serial recovery needed: $*" >&2
	reboot_now
}

# Writes the first $2 bytes of $1 (file or device) to stdout. Reads in 4 KiB
# blocks and the tail through a second dd, so that no tool beyond dd is needed.
emit_prefix() {
	local n=$(($2 / 4096)) r=$(($2 % 4096))
	dd if="$1" bs=4096 count="$n" 2>/dev/null
	[ "$r" -eq 0 ] || dd if="$1" bs=4096 skip="$n" count=1 2>/dev/null | dd bs=1 count="$r" 2>/dev/null
}

md5_prefix() {
	emit_prefix "$1" "$2" | md5sum | cut -d" " -f1
}

# UBNT keeps the kernel slot to boot from in the factory partition at offset
# 160. 0 = slot 1 = kernel1.
FLAG_OFFSET=160

# Reads the flag through the CHAR device (the block device is page-buffered
# and may return an old value). Prints 0, 1 or nothing.
read_flag() {
	local factory_c sum
	factory_c="/dev/mtd$(find_mtd_index factory)"
	[ -c "$factory_c" ] || return 1
	sum="$(dd if="$factory_c" bs=1 skip=$FLAG_OFFSET count=1 2>/dev/null | md5sum | cut -d" " -f1)"
	case "$sum" in
		"$NULL_MD5") echo 0 ;;
		"$ONE_MD5") echo 1 ;;
		*) return 1 ;;
	esac
}

# write_flag <0|1>: through the BLOCK device. A single byte to the char
# device is refused by the NAND driver ("attempt to write non page aligned
# data"); mtdblock does the read-modify-write of the page. This erases and
# rewrites the whole erase block of "factory" (lab: power-loss window).
write_flag() {
	local factory_b octal
	factory_b="$(find_mtd_part factory)"
	[ -b "$factory_b" ] || { echo "factory ($factory_b) not found" >&2; return 1; }
	case "$1" in 0) octal='\000' ;; 1) octal='\001' ;; *) return 1 ;; esac
	# shellcheck disable=SC2059
	printf "$octal" | dd of="$factory_b" bs=1 count=1 seek=$FLAG_OFFSET conv=notrunc 2>/dev/null || {
		echo "Boot index could not be written" >&2; return 1; }
	sync
	[ "$(read_flag)" = "$1" ] || { echo "Boot index is not $1 after writing" >&2; return 1; }
}

# Only md5sum and dd are used to read the flag; the original package found
# hexdump/od unusable in the RAM root of its build. Not verified for this base
# (lab), but this works either way.
ubnt_update_kernel_flag() {
	if [ "$(read_flag)" = 0 ]; then
		v "Boot index already points to slot 1, nothing to do"
		return 0
	fi
	v "Setting boot index to 0"
	write_flag 0 && v "Boot index set and verified"
}

# Copies the old kernel partition(s) to RAM before the first write. Nothing
# has been written yet, so a failure here is an abort_safe.
backup_old_kernel() {
	local p idx sz f dev
	for p in "$@"; do
		idx="$(find_mtd_index "$p")"
		dev="/dev/mtd$idx"
		sz="$(cat "/sys/class/mtd/mtd$idx/size" 2>/dev/null)"
		case "$p" in
			kernel1) f="$OLD_K1" ;;
			kernel2) f="$OLD_K2" ;;
			*) f="$OLD_K" ;;
		esac
		if ! { [ -c "$dev" ] && [ -n "$sz" ]; }; then
			abort_safe "cannot back up $p ($dev, size '$sz')"
		fi
		dd if="$dev" of="$f" bs=4096 2>/dev/null
		[ "$(wc -c < "$f")" = "$sz" ] || abort_safe "backup of $p has the wrong size"
	done
	OLD_KERNEL_VALID=1
	v "Old kernel saved to RAM"
}

# Writes the saved kernel and the original boot index back and checks both.
# Returns 0 if the old state is verified in flash again.
restore_old_kernel() {
	local ok=0 len
	[ "$OLD_KERNEL_VALID" = 1 ] || return 1
	echo "Restoring the old kernel and boot index" >&2
	if [ -f "$OLD_K" ]; then
		len="$(wc -c < "$OLD_K")"
		mtd write "$OLD_K" kernel && \
			[ "$(md5_prefix "/dev/mtd$(find_mtd_index kernel)" "$len")" = "$(md5_prefix "$OLD_K" "$len")" ] && ok=1
	else
		mtd write "$OLD_K1" kernel1 && mtd write "$OLD_K2" kernel2 && \
			[ "$(md5_prefix "/dev/mtd$(find_mtd_index kernel1)" "$(wc -c < "$OLD_K1")")" = "$(md5_prefix "$OLD_K1" "$(wc -c < "$OLD_K1")")" ] && \
			[ "$(md5_prefix "/dev/mtd$(find_mtd_index kernel2)" "$(wc -c < "$OLD_K2")")" = "$(md5_prefix "$OLD_K2" "$(wc -c < "$OLD_K2")")" ] && ok=1
	fi
	sync
	[ "$ok" = 1 ] || return 1
	if [ "$(read_flag)" != "$ORIG_FLAG" ]; then
		write_flag "$ORIG_FLAG" || return 1
	fi
	return 0
}

# Failure after the first kernel write but before the UBI volumes were
# touched: bring the old state back if possible, in any case reboot.
kernel_failed() {
	if restore_old_kernel; then
		abort_safe "$* - old kernel and boot index restored, the node should come back on the old firmware"
	else
		abort_broken "$* - old kernel could NOT be restored"
	fi
}

# The new kernel is larger than a slot. kernel1 and kernel2 are physically
# adjacent, so it is written across both.
prepare_kernel() {
	# Two layouts must be handled: a run that aborts after the kernel leaves
	# the device with the NEW layout, and the partition is then called
	# "kernel" instead of "kernel1"/"kernel2".
	local klen want stream_md5

	# The original boot index, before anything is written.
	ORIG_FLAG="$(read_flag)"
	[ -n "$ORIG_FLAG" ] || abort_safe "boot index could not be read or is neither 0 nor 1"

	# The kernel member is extracted once and compared with the tar stream.
	tar xO -f "$tar_file" "$board_dir/kernel" > "$KERNEL_FILE" || abort_safe "kernel extraction failed"
	klen="$(wc -c < "$KERNEL_FILE")"
	[ "$klen" -gt 0 ] || abort_safe "extracted kernel is empty"
	# The full kernel length is compared (not only whole 4 KiB blocks).
	want="$(md5_prefix "$KERNEL_FILE" "$klen")"
	stream_md5="$(tar xO -f "$tar_file" "$board_dir/kernel" | md5sum | cut -d" " -f1)"
	if ! { [ -n "$want" ] && [ "$want" != "$EMPTY_MD5" ] && [ "$want" = "$stream_md5" ]; }; then
		abort_safe "extracted kernel does not match the tar stream"
	fi

	if [ -n "$(find_mtd_part kernel)" ]; then
		prepare_kernel_new "$KERNEL_FILE" "$klen" "$want"
	else
		prepare_kernel_old "$KERNEL_FILE" "$klen" "$want"
	fi
}

# New layout: one slot of 6 MB, no slot switch. The boot index must be 0 -
# with 1 U-Boot would read 3 MB off, into the middle of the kernel.
prepare_kernel_new() {
	local kf="$1" klen="$2" want="$3"
	local kc attempt=1 got
	kc="/dev/mtd$(find_mtd_index kernel)"
	[ -c "$kc" ] || abort_safe "$kc not found"

	backup_old_kernel kernel

	while : ; do
		v "Writing kernel (new layout), $klen bytes (attempt $attempt)"
		mtd write "$kf" kernel || echo "mtd write kernel failed" >&2
		sync
		got="$(md5_prefix "$kc" "$klen")"
		if [ "$got" = "$want" ]; then
			v "Kernel read back and verified: $want"
			break
		fi
		echo "Kernel in flash differs (want $want, got $got)" >&2
		[ "$attempt" -lt 2 ] || kernel_failed "kernel readback failed twice"
		attempt=$((attempt + 1))
	done
	ubnt_update_kernel_flag || kernel_failed "boot index could not be set"
}

prepare_kernel_old() {
	local kf="$1" klen="$2" want="$3"
	local k1 k2 k1c k2c attempt=1 got
	k1="$(find_mtd_part kernel1)"
	k2="$(find_mtd_part kernel2)"
	k1c="/dev/mtd$(find_mtd_index kernel1)"
	k2c="/dev/mtd$(find_mtd_index kernel2)"
	if ! { [ -n "$k1" ] && [ -n "$k2" ]; }; then
		abort_safe "neither kernel nor kernel1/kernel2 found"
	fi
	if ! { [ -c "$k1c" ] && [ -c "$k2c" ]; }; then
		abort_safe "char devices $k1c/$k2c not found"
	fi

	backup_old_kernel kernel1 kernel2

	while : ; do
		v "Writing kernel (old layout), $klen bytes (attempt $attempt)"
		dd if="$kf" bs=1024 count=3072 | mtd write - "kernel1" || echo "mtd write kernel1 failed" >&2
		if [ "$klen" -gt 3145728 ]; then
			v "Rest to kernel2"
			dd if="$kf" bs=1024 skip=3072 | mtd write - "kernel2" || echo "mtd write kernel2 failed" >&2
		fi
		sync
		# Read through the char devices: the block devices are page-buffered
		# and return old content - that once caused a false alarm in the field.
		got="$( { emit_prefix "$k1c" 3145728; emit_prefix "$k2c" $((klen - 3145728)); } \
			| md5sum | cut -d" " -f1 )"
		if [ "$got" = "$want" ]; then
			v "Kernel read back and verified: $want"
			break
		fi
		echo "Kernel in flash differs (want $want, got $got)" >&2
		[ "$attempt" -lt 2 ] || kernel_failed "kernel readback failed twice"
		attempt=$((attempt + 1))
	done
	ubnt_update_kernel_flag || kernel_failed "boot index could not be set"
}

# Streams the rootfs from the tar into the volume and reads it back.
# Returns non-zero on any error.
write_rootfs() {
	local rlen="$1" rtype="$2" want="$3" ubidev rootvol

	nand_upgrade_prepare_ubi "$rlen" "$rtype" "" "0" || return 1
	ubidev="$(nand_find_ubi "$CI_UBIPART")"
	[ -n "$ubidev" ] || return 1
	rootvol="$(nand_find_volume "$ubidev" "$CI_ROOTPART")"
	[ -n "$rootvol" ] || return 1
	tar xO -f "$tar_file" "$board_dir/root" | ubiupdatevol "/dev/$rootvol" -s "$rlen" - || return 1
	sync
	[ "$(md5_prefix "/dev/$rootvol" "$rlen")" = "$want" ] || {
		echo "Rootfs volume differs from the image after writing" >&2
		return 1
	}
}

prepare_rootfs() {
	local ubidev mtdnum troot rlen rtype want

	# Preflight: nothing destructive yet. A failure here still allows the
	# restore of the old kernel and boot index.
	v "Checking the UBI device and the rootfs member"
	ubidev="$(nand_find_ubi "$CI_UBIPART")"
	if [ -z "$ubidev" ]; then
		mtdnum="$(find_mtd_index "$CI_UBIPART")"
		[ -n "$mtdnum" ] || kernel_failed "ubi partition $CI_UBIPART not found"
		ubiattach -m "$mtdnum"
		sync
		ubidev="$(nand_find_ubi "$CI_UBIPART")"
	fi
	[ -n "$ubidev" ] || kernel_failed "ubi device could not be attached"
	rlen="$(tar xO -f "$tar_file" "$board_dir/root" | wc -c)"
	[ "$rlen" -gt 0 ] || kernel_failed "rootfs member is empty or unreadable"
	want="$(tar xO -f "$tar_file" "$board_dir/root" | md5sum | cut -d" " -f1)"
	rtype="$(identify_tar "$tar_file" "$board_dir/root" "")"

	# From here on UBI volumes are removed: only abort_broken is left.
	v "Checking for remains of the stock firmware"
	troot="$(nand_find_volume "$ubidev" troot)"
	[ -n "$troot" ] && { ubirmvol "/dev/$ubidev" -N troot || true; }

	v "Writing rootfs"
	write_rootfs "$rlen" "$rtype" "$want" && return 0
	v "Rootfs write failed, retrying once"
	write_rootfs "$rlen" "$rtype" "$want" && return 0
	abort_broken "rootfs could not be written"
}

# Put the configuration into the new rootfs_data so that the preinit of the
# new system picks it up. nand_restore_config comes from /lib/upgrade/nand.sh
# and does what a normal sysupgrade does.
restore_config() {
	local conf="/tmp/sysupgrade.tgz"
	if [ ! -f "$conf" ]; then
		v "No saved configuration found - the new system starts in config mode"
		return 0
	fi
	v "Putting the configuration into the new rootfs_data ($(wc -c < "$conf") bytes)"
	if nand_restore_config "$conf"; then
		v "Configuration restored"
	else
		# Not fatal: the device boots, only in config mode.
		echo "Configuration could not be stored - the device starts in config mode" >&2
	fi
}

[ -n "$board_dir" ] || abort_safe "image is not a sysupgrade tar"

prepare_kernel
prepare_rootfs
restore_config

v "Reboot"
reboot_now
