# VeraDroid Mini 开发与实验路线

## Milestone 1 — 独立单应用运行环境（当前）
- [ ] `builder/mk-mini-rootfs.sh`：基于 AOSP 7.1 `kindle` 产物生成 `veradroid-mini-rootfs.tar.gz`（移除 VeraHome 完整桌面、MediaProvider、DownloadProvider、音频/媒体守护进程、冗余 locale/xbin）
- [ ] `android/MiniStub`：`<200 KB` 无界面 `CATEGORY_HOME` 跳板 + 极简顶部控制浮层（对比度 / 刷新模式 / 字体 / Wi-Fi / 退出回 Kindle）
- [ ] `host/` 独立目录运行（`/mnt/base-us/veradroid-mini` + `veradroid-mini-sys.img`），内置分层虚拟内存（`zram0 prio=100` + `vdswap.img prio=10`）与 256 MB 极限内存模式
- [ ] `pw2-5122`（256 MB）& `pw3-5162`（512 MB）实机仿真基准测试
- [ ] 官网独立专页 `https://veradroid.wenjin.jp/mini` 与一键安装包

## Milestone 2 — 系统底层突破（验证有效后同步反哺主线 VeraDroid）
- [ ] `lab/upstart-dualboot/`：`upstart` 早期 3 秒双系统引导（跳过 Amazon Java/X11 框架，仅保留 `powerd`/`wifid`，零刷机白赚 80–110 MB 真物理内存）
- [ ] `lab/rgb565-epd/`：低内存黑白机型 `gralloc` + `veradroid-epd` 16 位 `RGB565` 半带宽显示管线
- [ ] `lab/kmods/`：3.0.35 / 4.1.15 动态内核模块 `lz4.ko` 与真内核态 `ashmem.ko`
