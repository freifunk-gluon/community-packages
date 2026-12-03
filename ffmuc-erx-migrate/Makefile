# SPDX-License-Identifier: AGPL-3.0-only
include $(TOPDIR)/rules.mk

PKG_NAME:=ffmuc-erx-migrate
PKG_VERSION:=1
PKG_RELEASE:=1
PKG_LICENSE:=AGPL-3.0-only BSD-2-Clause MIT
PKG_LICENSE_FILES:=LICENSE LICENSE.darkxst-MIT LICENSE.autoupdater-BSD-2-Clause
PKG_MAINTAINER:=Freifunk München <hilfe@ffmuc.net>

include $(TOPDIR)/../package/gluon.mk

define Package/$(PKG_NAME)
  TITLE:=EdgeRouter X: migrate to the 6 MB kernel flash layout via autoupdater
  DEPENDS:=+gluon-core +gluon-autoupdater +micrond +ecdsautils +nand-utils
endef

define Package/$(PKG_NAME)/description
	Stage 2 of the EdgeRouter X / X SFP flash layout migration (two 3 MB
	kernel slots to one 6 MB slot), needed for OpenWrt 24.10 / Gluon 2025.1.
	Based on neanderfunk-erx-migrate (AGPL-3.0), see README.md.
endef

define Package/$(PKG_NAME)/conffiles
/etc/config/erx-migrate
endef

$(eval $(call BuildPackageGluon,$(PKG_NAME)))
