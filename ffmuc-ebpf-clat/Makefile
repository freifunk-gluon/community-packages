include $(TOPDIR)/rules.mk

PKG_NAME:=ffmuc-ebpf-clat
PKG_VERSION:=1
PKG_RELEASE:=5

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL=https://github.com/freifunkMUC/ebpf-clat.git
PKG_SOURCE_DATE:=2026-12-07
PKG_SOURCE_VERSION:=6c0b4870497a3079e864b292412c8c4b90447ce0

PKG_BUILD_DEPENDS:=bpftool/host

PKG_LICENSE:=GPL-3.0-only OR LGPL-2.1-only OR BSD-2-Clause
PKG_LICENSE_FILES:=LICENSE

include $(TOPDIR)/../package/gluon.mk
include $(INCLUDE_DIR)/bpf.mk

MAKE_PATH:=src

Build/Compile=$(call Build/Compile/Default)

MAKE_FLAGS+= \
	OUTPUT=$(PKG_BUILD_DIR)/build \
	CLANG=$(CLANG) \
	BPFTOOL=$(STAGING_DIR_HOST)/usr/sbin/bpftool \
	CLAT_INCLUDES="-I$(STAGING_DIR)/usr/include -I$(STAGING_DIR)/include" \
	CLANG_INCLUDES="-I$(TOOLCHAIN_DIR)/include -I$(STAGING_DIR)/usr/include -I$(STAGING_DIR)/include"

define Package/ffmuc-ebpf-clat
  TITLE:=eBPF-based CLAT binary (NAT46)
  DEPENDS:=$(BPF_DEPENDS) +libbpf +kmod-sched-core +respondd +libjson-c +wireguard-tools
  EXTRA_DEPENDS:=kernel (>=6.6)
endef

define Package/ffmuc-ebpf-clat/description
  eBPF-based CLAT. The init script starts one instance per WireGuard tunnel
  of ffbs-mesh-vpn-parker.
endef

define Package/ffmuc-ebpf-clat/install
	$(Gluon/Build/Install)
	$(INSTALL_DIR) $(1)/usr/sbin/
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/src/ebpf-clat $(1)/usr/sbin/ebpf-clat
	$(INSTALL_DIR) $(1)/usr/lib/respondd/
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/src/respondd.so $(1)/usr/lib/respondd/$(PKG_NAME).so
endef

$(eval $(call BuildPackageGluon,ffmuc-ebpf-clat))
