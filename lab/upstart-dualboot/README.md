# Upstart Direct-Boot for VeraDroid Mini

Reversible power-on Direct-Boot that boots straight into WeRead (`com.tencent.weread.eink`) while skipping Amazon `framework` (`cvm`) and `kppmainapp` (freeing 80-130 MB of physical RAM).

## 3-Layer Unbrickable Safety Net
1. **Opt-in Flag**: `/mnt/base-us/veradroid-mini/state/direct-boot.on` must exist; otherwise `/etc/upstart/veradroid-mini-boot.conf` exits 0 immediately and stock Kindle boots normally.
2. **One-Shot Override**: `/mnt/base-us/veradroid-mini/state/boot-kindle-once` is deleted on sight and exits 0 so the device boots into stock Kindle OS once.
3. **Boot-Loop Guard**: `/mnt/base-us/veradroid-mini/state/boot-fail-count` is incremented before launching Mini and reset to `0` in `afterboot.sh` once `sys.boot_completed=1` and WeRead is running. If `>= 2`, `direct-boot.on` is automatically removed and stock Kindle boots cleanly.

## Runtime Files (installed in `/mnt/base-us/veradroid-mini/boot/direct-boot/`)
- `veradroid-mini-boot.conf` — Upstart job installed to `/etc/upstart/veradroid-mini-boot.conf`
- `enable-direct-boot.sh` — Mounts rootfs `rw`, installs job, remounts `ro`, creates `direct-boot.on`
- `disable-direct-boot.sh` — Removes `direct-boot.on` and `/etc/upstart/veradroid-mini-boot.conf`, remounts `ro`
- `return-kindle.sh` — Stops Mini cleanly, arms `boot-kindle-once`, starts `framework`/`kppmainapp` (with `reboot` fallback)
