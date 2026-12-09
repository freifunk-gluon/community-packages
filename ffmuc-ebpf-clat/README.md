ffmuc-ebpf-clat
================

Gluon package for [ebpf-clat](https://github.com/freifunkMUC/ebpf-clat).

The init script starts one instance per WireGuard tunnel of
`ffbs-mesh-vpn-parker`, with the local prefix from `/tmp/xlat_range6` and the
well-known remote prefix `64:ff9b::`. The translator, its statistics and its
limitations are documented upstream.

The build needs clang 20 or later with the BPF target and bpftool 7.5 or
later. `Makefile` picks the newest installed clang; `make CLANG=...` overrides
it.
