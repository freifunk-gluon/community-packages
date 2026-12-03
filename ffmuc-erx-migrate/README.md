<!-- SPDX-License-Identifier: AGPL-3.0-only -->

# ffmuc-erx-migrate

Migrates an Ubiquiti EdgeRouter X / X SFP from the old flash layout (two 3 MB
kernel slots) to the new one (one 6 MB slot) through the regular autoupdater.
The kernel of OpenWrt 24.10 (Gluon 2025.1) does not fit into an old slot, and
OpenWrt blocks the update via `compat_version` 1.x -> 2.0.

The package is part of an intermediate Gluon v2023.2.x image. That image is
delivered by the normal autoupdater (compat 1.x -> 1.x). Once installed, the
package fetches the signed target image of the node's autoupdater branch, writes
kernel and rootfs across the old slots, keeps the configuration, and raises
`compat_version`.

**Flashing the kernel is not reversible remotely.** From the first kernel write
to the config restore (estimated 30-90 s) a power loss or a flash error needs a
serial console. Read the checks below before enabling it.

## Credits and licence

Derived from [neanderfunk-erx-migrate](https://github.com/Neanderfunk/packages/tree/62e92999266eb45adedf90e6102a5eef50a3d0ba/neanderfunk-erx-migrate)
(AGPL-3.0, Neanderfunk community; translated, restructured and hardened), which in
turn reimplements [darkxst/erx-migration](https://github.com/darkxst/erx-migration)
(MIT, Copyright (c) 2024 Tim L). This package is AGPL-3.0-only (`LICENSE`; the
upstream files name no version, so the conservative choice is used);
the MIT notice for the derived flash sequence is in `LICENSE.darkxst-MIT`, the
BSD-2-Clause notice for `newer-than.awk` (port of the autoupdater) in
`LICENSE.autoupdater-BSD-2-Clause`.

## site.conf

Without `erx_migrate` the package does nothing (no cron entry, no config).

```lua
erx_migrate = {
    -- board name -> model name looked up in the manifest
    targets = {
        ['ubnt,edgerouter-x'] = 'ubiquiti-edgerouter-x-ka',
        ['ubnt,edgerouter-x-sfp'] = 'ubiquiti-edgerouter-x-sfp-ka',
    },
    -- autoupdater branch -> directories with the signed manifest of the target release.
    -- Requested directly: a server that redirects only the real autoupdater is not followed.
    sources = {
        stable = {'http://example.org/target/stable/sysupgrade'},
    },
    version_pattern = 'v202[6-9].*', -- optional shell glob for the allowed target version
    min_uptime = 3600,             -- optional, seconds
    max_attempts = 3,              -- optional, attempts across reboots (1..20)
  bad_block_policy = 'strict',   -- optional: strict | nanddump | sysfs, see below
}
```

Switching it off without new firmware: remove the target model line from the
manifest (the package then only logs a deferral), or point `sources` at a
directory without that line. On a single node (survives upgrades):
`uci set erx-migrate.local=local; uci set erx-migrate.local.disabled=1;
uci commit erx-migrate`.

Staging of the rollout (`DATE`, `PRIORITY`) is not done by the package; waves are
controlled server side by what a node's branch directory serves. The manifest
only has to carry both fields.

## What is checked before anything is written

- Board is an ER-X / ER-X SFP, base is OpenWrt 23.05, old layout, boot index 0 or 1,
  bad block check passed (below), needed tools present.
- `autoupdater` is enabled; uptime at least `min_uptime`; enough RAM and `/tmp`.
- Manifest from `sources`: at least `good_signatures` valid signatures of the
  branch's keys (not lowered), correct branch, `DATE` and `PRIORITY` present,
  exactly one line for the target model, file name contains the model, version
  matches `version_pattern` and is newer than the installed release.
- Image: size (at most 16 MiB; `/tmp` needs that plus 20 MiB) and SHA256 of the manifest
  line, tar readable end to end, members streamed from the tar (no unpacked copy), `supported_devices` lists the board,
  kernel needs the new layout.
- Lock shared with the autoupdater; at most `max_attempts` attempts, counted in
  `/etc/erx-migrate.state` (kept by sysupgrade, status `started` / `gave-up`).

Log: `/tmp/erx-migrate.log` and `logread -e erx-migrate`.

## Bad block guard (top lab item)

A bad block inside kernel1/kernel2 makes `mtd write` shift the kernel; the readback
then fails and even the restore of the old kernel cannot reproduce the old content.
Two independent checks run, fail-closed (`bad_block_policy = 'strict'`):

- `sysfs`: `/sys/class/mtd/mtdN/bad_blocks` of the partition must be 0. It is not
  verified whether this counts per partition or for the whole chip; a chip-wide
  counter refuses every node with any bad block.
- `nanddump`: `nanddump --bb=skipbad` over the partition must deliver the full
  partition size (assumption about the tool's output, to be confirmed).

Counter values and dump sizes are logged. After the lab has shown how the counter
behaves, `nanddump` (or `sysfs`) can be chosen alone. Nothing here is verified on
hardware.

## Structure

`erx-migrate-run` (front-end: checks, download, state) -> `erx-migrate.sh`
(checks, config backup, handover) -> `erx-migrate-stage2.sh` (writer, runs in the
RAM root). The writer can be replaced with `erx-migrate.settings.writer`.

## Differences to the Neanderfunk package

See the PR description of the commit that added this package; in short: explicit
source directories, no signature cap, version/pattern/`DATE`/`PRIORITY`/`enabled`
checks, retry limit and state file, `supported_devices`, bad block and RAM
checks, old-kernel backup and restore, reboot instead of hang on early aborts,
checked and read-back rootfs write, full-length kernel compare, private UCI delta
dir, English text, no Neanderfunk-specific watchdog handling, no log CGI.

## Not covered

Other packages that reboot or write during the teardown must be inventoried by
whoever builds the firmware. Behaviour on real hardware (power loss, bad blocks,
tools in the RAM root) is untested.
