ffmuc-ebpf-clat
================

Gluon package for [ebpf-clat](https://github.com/freifunkMUC/ebpf-clat).

The init script starts one instance per WireGuard tunnel of
`ffbs-mesh-vpn-parker`, with the well-known remote prefix `64:ff9b::`. The
local prefix comes from `/tmp/xlat_range6.<interface>`, or from
`/tmp/xlat_range6` if that file does not exist. The translator, its statistics
and its limitations are documented upstream.

The build uses the BPF toolchain and the host bpftool of OpenWrt. Gluon
configures OpenWrt to use the `clang` of the build host, which must be version
20 or later for ebpf-clat.
