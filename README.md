# kinadriod — Ultra-Slim E-Ink Android Container for Kindle

> **开源声明与致谢**：本项目基于 [xyc0677/veradroid-mini](https://github.com/xyc0677/veradroid-mini)（及上游 [xyc0677/veradroid](https://github.com/xyc0677/veradroid)）深度裁剪与二次开发，完整保留并遵循 **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)** 开源协议，详见 [LICENSE](LICENSE)、[NOTICE](NOTICE)、[CONTRIBUTORS.md](CONTRIBUTORS.md) 与 [THIRD_PARTY.md](THIRD_PARTY.md)。  
> 本仓库**仅包含开源脚本与源代码**，不包含任何第三方闭源 APK（如微信读书等）、商业字体、亚马逊官方固件或系统镜像。

**kinadriod** 是一套面向越狱 Kindle（覆盖 **256 MB / 512 MB / 1 GB RAM** 及全系型号，并在 **Kindle Voyage 512 MB 单核老机**上完成长时间实测调优）的超精简墨水屏安卓阅读环境。

---

## 核心特性

### 1. 极致轻量化与省电架构
- **宿主运行链大幅瘦身**：将后台脚本精简至最小核心集合，移除网页后台、诊断上传、动态扩容、后台无限编译等重负载模块，实现 **120 秒零 JVM 看门狗**。
- **双应用独占内存模式（`DUAL_APP_EXCLUSIVE=1`）**：在主阅读软件（如微信读书墨水屏版）与第二软件（如 EinkBro）之间切换时自动释放非前台应用，保障 512 MB 老机型流畅不 OOM。
- **按需一键 AOT 预编译加速**：启动后默认零阻塞秒进桌面，可在顶部控制面板一键将已安装应用预编译为本地 ARM 机器码（`speed`），彻底消除长期运行时的 JIT 解释卡顿。
- **硬件级省电与真深度休眠**：
  - **纯事件驱动锁屏休眠**：锁屏期间零 D-Bus 轮询、零定时器唤醒，支持 Kindle `powerd` 正常进入硬件 **Suspend-to-RAM (`mem`)** 深度挂起；
  - **锁屏瞬间硬件断电**：锁屏立即关闭 KV 侧边压感键（`fsr_keypad`）与前光驱动电路，CPU 切换至 `powersave`；
  - **Wi-Fi 真硬件断电**：内置 Wi-Fi 开关直接调用 Kindle 原生飞行模式接口（`wirelessEnable 0`），彻底切断无线芯片供电；
  - **彻底关灯防微光**：点击「关灯」强制同步关闭自动亮度与 `/sys/class/backlight/*/brightness`，唤醒后自动压制 KV 底光回亮；
  - **阅读态静态锁频 + 15 Hz VSync**：收紧 `ondemand` 升频门槛（`up_threshold=90`）让静态看书稳居 396 MHz 低压档，翻页/触摸仍瞬间拉满 996 MHz 保持流畅手感。

### 2. 100% 扁平纯黑白墨水屏 UI（`MiniStub`）
- **极简桌面（`KioskActivity`）**：纯黑白无渐变无阴影扁平界面，集成快速启动入口、纯平背光条、Wi-Fi、清残影、字体与壁纸入口。
- **悬浮顶部控制面板（`MiniPanelActivity`）**：阅读软件内顶部下拉通过内核 `inotify` 零延迟悬浮弹出（~0.2s 秒开，零额外 JVM 启动）；简洁 4 行布局支持背光调节/一键关灯、清晰/极速刷新、反色、角标开关、Wi-Fi、**硬件自适应蓝牙开关**、字体、壁纸、一键加速、卸载，以及底栏并排「回到桌面 / 返回 Kindle 书架」（切换软件统一回桌面点击任意用户自装应用图标）。
- **右上角半透明悬浮角标（`CornerHud`）**：`13.5sp` 半透明时间 + 电量角标，100% 触摸穿透不遮挡翻页，桌面自动隐藏、进入阅读软件自动显示，零轮询定时器。

### 3. 硬件自适应主机蓝牙（全机型通用）
- 保持安卓容器极度精简（不塞入笨重的 `Bluetooth.apk`），改由 Kindle 主机层自动检测蓝牙硬件（`/sys/class/bluetooth/hci0` 或 `com.lab126.btfd`）：
  - **KV / KPW3 等无蓝牙机型**：自动隐藏蓝牙按钮，0 内存、0 耗电；
  - **KPW4 / KPW5 / Oasis / Scribe 等带蓝牙机型**：控制面板自动显示「蓝牙 开/关」，关闭即断电。

### 4. 自定义全局字体、透明 PNG 壁纸与自装 APK（专属 `kinadriod/` 用户目录）
- **自定义字体**：将 `.ttf` / `.otf` / `.ttc` 放入 Kindle U 盘根目录的 `kinadriod/fonts/`，在面板「字体」中一键切换（内置 2 次启动失败自动回退默认字体保护）。
- **透明 PNG 息屏壁纸**：将 `.png` / `.jpg` 放入 `kinadriod/screensaver/`，带透明通道（RGBA）的 PNG 锁屏时自动叠加在当前阅读正文之上，支持「壁纸轮换 / 固定单张 / Kindle 原生壁纸」三种模式。
- **自由安装安卓软件**：将任意喜欢的 32 位 ARM `.apk`（微信读书、晋江、起点、番茄、多看等）放入 `kinadriod/apks/`，下次进入 `kinadriod` 自动静默安装并显示在桌面上。

---

## 目录说明

- `host/boot/`：Kindle 宿主启动、休眠、省电、冻结、网络、字体与壁纸控制脚本
- `host/models/`：全系 Kindle 机型硬件适配配置（KV / KPW / KOA / KT / Scribe / 256M–1G）
- `android/MiniStub/`：纯黑白扁平化桌面、悬浮控制面板与右上角悬浮角标源码
- `android/patches/` & `builder/`：Micro-AOSP 精简补丁与镜像构建脚本
- `installer/`：KUAL 扩展与设备端补丁安装脚本
- `docs/`：架构说明与使用指南

---

## 快速部署（单目录极简结构 `kinadriod/`）

所有系统文件、镜像、字体、壁纸与安装包全部统一收拢在 Kindle U 盘的**单个 `kinadriod/` 文件夹**内，U 盘根目录干净整洁：
- `kinadriod/kinadriod-sys.img`：Android 7.1 系统镜像
- `kinadriod/apks/`：拖入任意自选软件 `.apk` 自动安装
- `kinadriod/fonts/`：拖入 `.ttf` / `.otf` / `.ttc` 自定义全局字体
- `kinadriod/screensaver/`：拖入透明 PNG / JPG 息屏壁纸
- `documents/kinadriod.sh`：Kindle 书架启动入口

1. 将底层运行文件（`bin/`、`kmod/`、`kinadriod-sys.img`）与本仓库的 `host/boot/`、`host/models/`、`host/entries/` 放入 Kindle U 盘的 `kinadriod/` 目录（所有 `.sh` / `.conf` 须保持 Unix `LF` 换行）。
2. 按 `android/MiniStub/build.sh` 编译并以 AOSP platform 密钥签名生成 `MiniStub.apk`，放入 `kinadriod/apps/MiniStub.apk`。
3. 将 `host/entries/kinadriod.sh` 复制到 Kindle U 盘 `documents/kinadriod.sh`。
4. 在 Kindle 书架点击 `kinadriod` 即可启动。

---

## 许可协议与免责声明

- 本项目自身源代码与脚本沿用 **GNU GPL v3.0 或更高版本（`GPL-3.0-or-later`）**，详见 [LICENSE](LICENSE)。
- 上游项目 **VeraDroid / VeraDroid Mini** 版权归原作者 **ajie ([@xyc0677](https://github.com/xyc0677))** 及社区贡献者所有。
- "Kindle" 为 Amazon.com, Inc. 注册商标，"Android" 为 Google LLC 注册商标。本项目与 Amazon、Google 或任何第三方应用厂商无任何隶属关系。
