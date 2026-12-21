ffmuc-ebpf-clat
================

Gluon package for [ebpf-clat](https://github.com/freifunkMUC/ebpf-clat).

The init script starts one instance per WireGuard tunnel of
`ffbs-mesh-vpn-parker`, with the local prefix from `/tmp/xlat_range6` and the
well-known remote prefix `64:ff9b::`. The translator, its statistics and its
limitations are documented upstream.

The build uses the BPF toolchain and the host bpftool of OpenWrt. Gluon
configures OpenWrt to use the `clang` of the build host, which must be version
20 or later for ebpf-clat.
