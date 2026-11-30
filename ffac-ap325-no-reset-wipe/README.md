# ffac-ap325-no-reset-wipe

APBoot on the Aruba AP-32x erases both images and the U-Boot environment when
the reset button is held during boot. It skips that when the environment
variable `disable_reset_button` is `yes`, so this package sets it on
`aruba,ap-32x` at first start and on every `gluon-reconfigure` (repairing a
broken `fw_env.config` first).

The [bootloader fix](https://github.com/lukasstockner/ap325-apboot-openwrt/pull/7)
removes the feature entirely, but only after reflashing APBoot; running devices
need the variable.
