#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
#
# erx-migrate.sh - move an EdgeRouter X from the old to the new flash layout
#
# Derived from neanderfunk-erx-migrate (AGPL-3.0, https://github.com/Neanderfunk/packages),
# which in turn reimplements https://github.com/darkxst/erx-migration
# (MIT, Copyright (c) 2024 Tim L, see LICENSE.darkxst-MIT).
#
# Why: the old layout has two kernel slots of 3 MB each. The kernel 6.6 of
# OpenWrt 24.10 (Gluon 2025.1) does not fit. The new layout has one 6 MB slot.
#
# Trick: nothing is repartitioned. kernel1 and kernel2 are physically adjacent,
# the new kernel is written across both, and the UBNT boot index in the factory
# partition (offset 160) is set to slot 1 so that U-Boot always starts there.
# The new partition table comes from the DTS of the new firmware.
#
# Usage on the device:
#   sh erx-migrate.sh --check                 only check, change nothing
#   sh erx-migrate.sh /tmp/image.bin          migrate
#   SHA256=<sum> sh erx-migrate.sh /tmp/image.bin
#   UNATTENDED=1 sh erx-migrate.sh ...        no confirmation (used by erx-migrate-run)
#   NO_CONFIG=1 ...                           deliberately start with an empty configuration
#
# Everything before the line "From here on the device is touched" is checks
# without write access to flash.

# shellcheck source=/dev/null
. /lib/functions.sh
include /lib/upgrade
# shellcheck source=/dev/null
. /usr/share/libubox/jshn.sh

export VERBOSE=1
IMAGE="${1:-}"
STAGE2="${STAGE2:-/tmp/erx-migrate-stage2.sh}"
SHA256="${SHA256:-}"

red()   { printf '\033[0;31m%s\033[0m\n' "$*"; }
green() { printf '\033[0;32m%s\033[0m\n' "$*"; }

fail() {
	red "ERROR: $*"
	logger -t erx-migrate "ERROR: $*" 2>/dev/null
	exit 1
}

LOCK="/var/lock/autoupdater.lock"
HANDOVER="/tmp/erx-migrate.handover"

# Hold the autoupdater lock while this script runs. Re-enter once so that the
# whole sequence, including the handover to stage 2, is inside it.
if [ -z "${ERX_HAS_LOCK:-}" ]; then
	if ! command -v flock >/dev/null 2>&1; then
		fail "flock not found. Without the lock the autoupdater or other jobs may reboot the node in the middle of the migration."
	fi
	export ERX_HAS_LOCK=1
	# With interpreter and absolute path: flock runs its argument via PATH, and
	# erx-migrate.sh is not in it (the re-entry would fail silently with 111).
	SELF="$0"
	case "$SELF" in /*) ;; *) SELF="$PWD/$SELF" ;; esac
	exec flock "$LOCK" /bin/sh "$SELF" "$@"
fi

cleanup() {
	# The unpacked image and the config backup occupy RAM.
		[ -n "${CONF_TAR:-}" ] && rm -f "$CONF_TAR"
	rm -rf /tmp/erx-conf-patch /tmp/erx-image-meta.json "/tmp/erx-kernel.bin"
}
trap cleanup EXIT
trap 'cleanup; exit 1' INT TERM

# --- Checks, all of which must pass --------------------------------------

check_tools() {
	local t missing="" NEED_TOOLS=""
	case "${BAD_BLOCK_POLICY:-strict}" in strict|nanddump) NEED_TOOLS="nanddump" ;; esac
	for t in hexdump dd md5sum sha256sum tar mtd ubiattach ubirmvol ubiupdatevol \
		fwtool jsonfilter uci sysupgrade sync $NEED_TOOLS; do
		command -v "$t" >/dev/null 2>&1 || missing="$missing $t"
	done
	[ -z "$missing" ] || fail "required tools missing:$missing"
	echo "  Tools:            present"
}

check_board() {
	case "$(board_name)" in
		ubnt,edgerouter-x|ubnt,edgerouter-x-sfp) ;;
		*) fail "wrong board: $(board_name)" ;;
	esac
	echo "  Board:            $(board_name)"
}

# The kernel partitions are NAND. A bad block inside them shifts the written
# stream (mtd write skips bad blocks), the readback fails after the old kernel
# is overwritten, and the restore cannot reproduce the old content either.
# Two independent checks, fail-closed by default (BAD_BLOCK_POLICY):
#   sysfs     /sys/class/mtd/mtdN/bad_blocks of the partition must be 0. Whether
#             this counter is per partition or for the whole chip is not
#             verified (lab). A chip-wide counter refuses every node with any
#             bad block anywhere.
#   nanddump  "nanddump --bb=skipbad" over the whole partition must deliver as
#             many bytes as the partition has; a bad block makes it shorter.
# Policy "strict" (default): both must pass. "nanddump": only the dump check
# (use once the lab showed that the counter is chip-wide). "sysfs": only the
# counter. Counter values and dump sizes are always logged.
check_bad_blocks() {
	local p idx f n sz got policy="${BAD_BLOCK_POLICY:-strict}"
	case "$policy" in strict|nanddump|sysfs) ;; *) fail "unknown bad_block_policy '$policy'." ;; esac
	for p in "$@"; do
		idx="$(find_mtd_index "$p")"
		sz="$(cat "/sys/class/mtd/mtd$idx/size" 2>/dev/null)"
		case "$policy" in strict|sysfs)
			f="/sys/class/mtd/mtd$idx/bad_blocks"
			[ -r "$f" ] || fail "cannot read the bad block counter of $p ($f)."
			n="$(cat "$f" 2>/dev/null)"
			case "$n" in ''|*[!0-9]*) fail "bad block counter of $p is not a number." ;; esac
			logger -t erx-migrate "bad block counter of $p: $n"
			[ "$n" -eq 0 ] || fail "$n bad block(s) reported for $p. Refusing: a bad block in the kernel area makes the kernel write unsafe."
			;;
		esac
		case "$policy" in strict|nanddump)
			case "$sz" in ''|*[!0-9]*) fail "size of $p unknown." ;; esac
			got="$(nanddump --bb=skipbad -l "$sz" "/dev/mtd$idx" 2>/dev/null | wc -c)"
			logger -t erx-migrate "nanddump of $p: $got of $sz bytes"
			[ "$got" = "$sz" ] || fail "nanddump delivered $got of $sz bytes for $p (bad block or read error). Refusing."
			;;
		esac
	done
	echo "  Bad blocks:       none found (policy $policy)"
}

check_layout() {
	local compat idx p
	compat="$(uci -q get system.@system[0].compat_version)"
	if [ "$compat" = "2.0" ]; then
		fail "device is already migrated (compat_version 2.0), nothing to do."
	fi
	echo "  compat_version:   ${compat:-<not set>}  (expected: empty or 1.x)"

	# Two layouts are acceptable. If a run aborts after the kernel was written,
	# the device is left with the NEW layout: the partition is then called
	# "kernel" instead of "kernel1"/"kernel2".
	for p in factory ubi; do
		find_mtd_part "$p" >/dev/null 2>&1 || fail "partition '$p' not found."
	done
	if [ -n "$(find_mtd_part kernel)" ]; then
		LAYOUT=new
		echo "  Layout:           NEW (one slot 'kernel'), migration partly done"
		echo "                    -> only the rootfs is missing"
	elif [ -n "$(find_mtd_part kernel1)" ] && [ -n "$(find_mtd_part kernel2)" ]; then
		LAYOUT=old
		echo "  Layout:           old (kernel1 + kernel2), full migration"
	else
		fail "neither 'kernel' nor 'kernel1'/'kernel2' found - unknown layout."
	fi

	idx="$(hexdump -s 160 -n 1 -e '/1 "%X"' "/dev/mtd$(find_mtd_index factory)" 2>/dev/null)"
	echo "  Boot index:       ${idx:-<unreadable>} (0 = slot 1)"
	case "$idx" in
		0|1) ;;
		*) fail "boot index is '${idx:-empty}', expected 0 or 1. Refusing: the boot flag is unknown." ;;
	esac
	if [ "$LAYOUT" = new ] && [ "$idx" != "0" ]; then
		fail "new layout, but boot index is $idx. U-Boot would then read 3 MB off, into the middle of the kernel."
	fi

	if [ "$LAYOUT" = new ]; then
		check_bad_blocks kernel
	else
		check_bad_blocks kernel1 kernel2
	fi
}

check_stage2() {
	[ -f "$STAGE2" ] || fail "$STAGE2 is missing - copy both scripts to the device."
	echo "  Stage 2:          $STAGE2"
}

check_image() {
	local actual klen meta="/tmp/erx-image-meta.json"

	[ -n "$IMAGE" ] || fail "no image given."
	[ -f "$IMAGE" ] || fail "$IMAGE not found."

	if [ -n "$SHA256" ]; then
		actual="$(sha256sum "$IMAGE" | cut -d' ' -f1)"
		[ "$actual" = "$SHA256" ] || fail "checksum mismatch: expected $SHA256, got $actual"
		echo "  Checksum:         matches"
	else
		red  "  Checksum:         NOT checked (set SHA256=)"
	fi

	# The image must name this very board in its metadata (ER-X vs ER-X SFP).
	rm -f "$meta"
	fwtool -q -i "$meta" "$IMAGE" || fail "$IMAGE carries no fwtool metadata."
	[ -s "$meta" ] || fail "$IMAGE carries no fwtool metadata."
	if ! jsonfilter -i "$meta" -e '@.supported_devices[*]' 2>/dev/null | grep -qx "$(board_name)"; then
		fail "the image does not list $(board_name) in supported_devices."
	fi
	echo "  supported_devices: lists $(board_name)"

	board_dir="$( (tar tf "$IMAGE" | grep -m1 '^sysupgrade-.*/$') 2>/dev/null)"
	board_dir="${board_dir%/}"
	[ -n "$board_dir" ] || fail "$IMAGE is not a sysupgrade tar."

	# The whole tar must read cleanly. Nothing is unpacked here: stage 2
	# streams the members from the tar (no truncated copy in RAM).
	tar xO -f "$IMAGE" >/dev/null 2>&1 || fail "the image tar is corrupt."
	tar tf "$IMAGE" 2>/dev/null | grep -qx "$board_dir/kernel" || fail "no kernel in the image."
	tar tf "$IMAGE" 2>/dev/null | grep -qx "$board_dir/root" || fail "no root in the image."

	klen="$(tar xO -f "$IMAGE" "$board_dir/kernel" 2>/dev/null | wc -c)"
	echo "  Image:            $board_dir"
	echo "  Kernel size:      $klen bytes"
	if [ "$klen" -le 3145728 ]; then
		fail "the kernel fits into a 3 MB slot. This is not an image for the new layout; a migration would be pointless."
	fi
	[ "$klen" -le 6291456 ] || fail "kernel larger than 6 MB, does not fit the new layout either."
	echo "  -> needs the new layout, as expected"
}

# The compat_version is the only protection against a migrated node later
# accepting an image for the OLD layout. fwtool_check_image compares the major
# version of the image with that of the device and refuses on a mismatch -
# provided the device reports the new one.
#
# The restored configuration has a hole here: /etc/config/system is part of
# the backup, and config_generate writes its own compat_version only if the
# file is missing or empty, so a restored file wins. Without the fix below the
# migrated node would report 1.1 again and accept a 2023.2 image.
image_compat_version() {
	local meta="/tmp/erx-image-meta.json"
	rm -f "$meta"
	fwtool -q -i "$meta" "$IMAGE" || return 1
	[ -s "$meta" ] || return 1
	jsonfilter -i "$meta" -e '@.compat_version' 2>/dev/null
}

raise_compat_version() {
	local tgz="$1" new="$2" work="/tmp/erx-conf-patch"

	rm -rf "$work"
	mkdir -p "$work/delta" || return 1
	( cd "$work" && tar xzf "$tgz" ) || return 1
	[ -f "$work/etc/config/system" ] || return 1

	# Own config dir and own delta dir: pending uncommitted changes of the
	# running system (default delta dir /tmp/.uci) must neither end up in the
	# archive nor be committed by us.
	uci -c "$work/etc/config" -t "$work/delta" set "system.@system[0].compat_version=$new" || return 1
	uci -c "$work/etc/config" -t "$work/delta" commit system || return 1
	rm -rf "$work/delta"

	# With "." as argument the paths carry a leading "./". The preinit unpacks
	# with "tar xzf /sysupgrade.tgz" in the root directory, which does not care.
	( cd "$work" && tar czf "$tgz.new" . ) || return 1
	mv "$tgz.new" "$tgz" || return 1
	rm -rf "$work"
}

echo "=== EdgeRouter X migration, precheck ==="
check_board
check_tools
check_layout
check_stage2
if [ "$IMAGE" = "--check" ]; then
	echo
	green "Precheck without image passed. Call again with an image path."
	exit 0
fi
check_image

# Back up the configuration before the system is torn down.
#
# The template (darkxst) does not, and loses the settings: stage 2 rebuilds the
# UBI volumes, rootfs_data is empty afterwards. The file lives in tmpfs and
# survives the switch to the RAM root; stage 2 puts it into the fresh
# rootfs_data with nand_restore_config, where the preinit of the new system
# finds it - the same way a normal sysupgrade does.
CONF_TAR="/tmp/sysupgrade.tgz"
if [ "${NO_CONFIG:-0}" = "1" ]; then
	echo "  Configuration:    deliberately NOT kept (NO_CONFIG=1)"
	rm -f "$CONF_TAR"
else
	rm -f "$CONF_TAR"
	# The archive contains keys and password hashes.
	if ( umask 077; sysupgrade -b "$CONF_TAR" >/dev/null 2>&1 ) && [ -s "$CONF_TAR" ]; then
		echo "  Configuration:    saved to $CONF_TAR ($(wc -c < "$CONF_TAR") bytes)"

		IMAGE_COMPAT="$(image_compat_version)"
		[ -n "$IMAGE_COMPAT" ] || fail "the image names no compat_version; without it the downgrade protection cannot be set"
		if raise_compat_version "$CONF_TAR" "$IMAGE_COMPAT"; then
			echo "  compat_version:   raised to $IMAGE_COMPAT in the backup"
		else
			fail "could not raise compat_version to $IMAGE_COMPAT."
		fi
	else
		fail "could not back up the configuration. Use NO_CONFIG=1 to start without it on purpose."
	fi
fi

echo
if [ "${NO_CONFIG:-0}" = "1" ]; then
	red "This deletes all settings of the device."
else
	red "This rewrites kernel and rootfs. The configuration is kept, but the"
	red "attempt can fail - the device then comes up in config mode."
fi
# UNATTENDED=1 skips the question. Meant for the call from erx-migrate-run,
# where nobody sits at the terminal. Do not set it by hand - the question is
# the last place where a typo in the image path is noticed.
if [ "${UNATTENDED:-0}" = "1" ]; then
	echo "Continue? (yes/no) yes   [UNATTENDED=1]"
else
	printf 'Continue? (yes/no) '
	read -r answer
	[ "$answer" = "yes" ] || { echo "Aborted."; exit 0; }
fi

# --- From here on the device is touched ----------------------------------

# During the teardown, sysupgrade sends TERM and then KILL to all processes
# and the node must not be rebooted by anything else. Stop micrond (it runs
# the periodic jobs). Other packages that may reboot the node must be
# inventoried by whoever builds the firmware (see README).
if [ -x /etc/init.d/micrond ]; then
	/etc/init.d/micrond stop >/dev/null 2>&1 && echo "  micrond:          stopped"
fi

install_bin /sbin/upgraded

# Point of no return. From now on the operation ends with a reboot only,
# which also wipes tmpfs. The trap must go here, otherwise it would remove the
# image and the config backup that stage 2 still needs.
trap - EXIT INT TERM

logger -t erx-migrate "Handing over to stage 2, all sessions are ended."
v "Handing over to stage 2, all sessions are ended."

# From here on nobody may touch the image, stage 2 still needs it.
# sysupgrade ends all processes during teardown, including a caller of this
# script. The file tells it not to clean up afterwards.
: > "$HANDOVER"

json_init
json_add_string prefix "/tmp/root"
json_add_string path "$IMAGE"
json_add_boolean force 1
json_add_string command "sh $STAGE2"
json_add_object options
json_add_int save_partitions 0
json_close_object
ubus call system sysupgrade "$(json_dump)"

# The call returns at once even on success: procd exec's upgraded, ubus
# reports "Connection failed" (10), and stage 2 reads the image about 10 s
# later. Its exit code means nothing. Just wait until the teardown ends us.
sleep 300

# Still alive: stage 2 did not start. The node keeps running normally, but
# micrond is stopped. Undo that, otherwise it stays without periodic jobs
# until someone reboots it.
rm -f "$HANDOVER"
cleanup
[ -x /etc/init.d/micrond ] && /etc/init.d/micrond start >/dev/null 2>&1
fail "stage 2 did not start, micrond is running again."
