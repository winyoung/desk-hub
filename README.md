# Desk Hub

将闲置的 **Android 电子相框**（如 Uhale / Frameo 等 Android 6+ 平板相框，1280×800）改造成一台 **Apple Silicon Mac 实时硬件监控副屏**，同时附带一个超轻量的 **原生 macOS SwiftUI 顶部状态栏监控浮层**。

> Turn a budget Android digital photo frame (Uhale / Frameo, Android 6.0+) into a real-time hardware & thermal dashboard for your Apple Silicon Mac — paired with a native SwiftUI macOS menu bar telemetry widget.

---

## 效果预览

### 电子相框 1280×800 监控大屏
![Desk Hub Photo Frame Dashboard](docs/dashboard.png)

### macOS 原生顶部状态栏与监控浮层
<p align="center">
  <img src="docs/menubar-popover.png" alt="Desk Hub macOS Menu Bar Popover" width="420" />
</p>

---

## 核心特性

### 1. 相框端 1280×800 高对比度监控看板
- **硬件与散热全览**：CPU/GPU 实时温度（按温变色）、活跃率圆环、E/P 核频率、双风扇实时转速（RPM）、整机/芯片/屏幕/内存功耗（W）、统一内存与 Swap 占用、电池与输入功率。
- **12+ 核逐核柱状图**：E-Core / P-Core 每个核心的实时负载柱状图。
- **原生应用内存排行榜（3 列 × 6 行，Top 18）**：自动按 `.app` 合并主进程与全部 Helper/Renderer 子进程，展示**原生彩色 macOS 应用图标 + 本地化应用名 + 内存条 + 精确 GB/MB + CPU%**，过滤掉看不懂的底层杂项进程。
- **极致兼容老硬件**：前端采用**零外部依赖 ES5 + Canvas 2D** 编写，专门适配 Android 6.0.1 内置 WebView（Chrome 44）与 1GB 内存设备；DOM 原地复用 + 单请求防分裂守卫，7×24 小时常亮不泄漏内存。
- **服务端更新自动刷新**：检测到 `uiVersion` 变更时相框自动无感重载页面。

### 2. 原生 macOS 顶部状态栏浮层（SwiftUI）
- **iStat 风格双行紧凑状态栏**：固定等宽不抖动，实时显示 `CPU 温度 + 状态标签 (HUB/MAC) | ↑ 上行 / ↓ 下行网速`，自动适配深浅色状态栏。
- **原生毛玻璃弹出面板**：点开直接查看 CPU、GPU、内存、散热/功耗、网速/磁盘以及完整的可滚动应用内存列表。
- **一键关闭应用**：应用列表右侧点 `×` 优雅退出应用（等同 `Cmd + Q`），按住 `Option (⌥)` 点击可强制退出（自动保护 Finder）。
- **收纳式设置面板**：点击右上角齿轮即可远程控制相框（刷新、亮屏/息屏、4 档亮度、切换监控屏/原厂相框）及管理本机后台服务。

### 3. 超低功耗 & 零磁盘损耗
- 依托 `macmon` 免 `sudo` 读取 Apple Silicon 传感器，整套服务 + 状态栏合计仅占 **~1% 单核 CPU**、**~150 MB 内存**（额外功耗约 0.05W~0.15W）。
- 浮层合上时零 SwiftUI 重绘，闲置时自动暂停应用列表子进程采样。
- 全程 0 磁盘写入，不伤 SSD，不持有防休眠锁（不影响 Mac 自动息屏）。

---

## 环境要求

- **Mac**：Apple Silicon（M1 / M2 / M3 / M4 系列）+ macOS
- **依赖**：
  - Node.js >= 18（无任何 npm 第三方依赖）
  - [macmon](https://github.com/vladkens/macmon)（`brew install macmon`）
  - Xcode Command Line Tools（用于编译 Swift 状态栏与原生图标工具：`xcode-select --install`）
  - 可选：`adb`（`brew install android-platform-tools`，用于首次配置或远程控制 Android 相框）

---

## 快速安装与启动

```bash
git clone https://github.com/winyoung/desk-hub.git
cd desk-hub
./scripts/install.sh
```

`install.sh` 会自动完成：
1. 检查并安装 `macmon`；
2. 编译原生工具 `scripts/gui-apps` 与状态栏应用 `menubar/DeskHubMenu.app`；
3. 注册两个用户级 `LaunchAgent`（`com.deskhub.monitor` 与 `com.deskhub.menubar`），实现开机自动在后台启动。

安装完成后：
- **本机浏览器预览**：打开 `http://127.0.0.1:3456`（加 `?mask=1` 可隐藏主机名与真实局域网 IP，方便截屏分享）
- **顶部状态栏**：自动出现 `温度 | 实时网速` 图标，点击即可展开浮层
- **相框访问地址**：使用终端打印的 `http://<你的Mac局域网IP>:3456`

### 日常手动启动 / 重启

正常情况下两个后台服务会随 macOS 登录自动启动；如果你主动退出了状态栏图标或需要重启：

```bash
# 重新启动顶部状态栏图标（二选一）
open ./menubar/DeskHubMenu.app
# 或通过 LaunchAgent 拉起
launchctl kickstart -k gui/$(id -u)/com.deskhub.menubar

# 重启后台硬件监控服务
launchctl kickstart -k gui/$(id -u)/com.deskhub.monitor
```

### 卸载

```bash
./scripts/uninstall.sh
```

卸载脚本会停止并清理那两个用户级 LaunchAgent，不留任何系统级残留。

---

## Android 电子相框改造参考（以 Uhale Android 6.0.1 为例）

1. **开启 ADB 调试**：用支持数据传输的 USB 线（部分设备需用 USB-A 转 Type-C 线）将相框连到 Mac，在相框设置中开启 USB 传输或开发者调试并允许授权，确认 `adb devices` 能看到设备。
2. **安装免费开源全屏客户端 [WallPanel](https://github.com/TheTimeWalker/wallpanel-android/releases)**（支持 Android 4.4+，无水印）：
   ```bash
   adb install -r WallPanelApp-prod-universal-*.apk
   ```
3. **配置 WallPanel**：
   - 将 Dashboard URL 设为 `http://<你的Mac局域网IP>:3456`；
   - 开启 **Fullscreen**、**Prevent Sleep**、**Start on Boot**、**Refresh on Disconnect**，关闭屏保。
4. **设为纯监控屏 & 保护调试口（可选，均无损可逆）**：
   ```bash
   # 保持屏幕常亮
   adb shell settings put system screen_off_timeout 2147483647
   adb shell svc power stayon true

   # 禁用 OTA 自动更新（防止后续固件升级封掉 ADB）
   adb shell "su -c 'pm disable com.adups.fota'"

   # 暂时禁用原厂相框桌面，开机直接进 WallPanel（随时可用 frame-ctl.sh uhale 恢复）
   adb shell "su -c 'pm disable com.zeasn.frame'"

   # 开启无线 ADB（拔掉 USB 线后也可远程控制）
   adb shell "su -c 'setprop service.adb.tcp.port 5555; setprop persist.adb.tcp.port 5555; stop adbd; start adbd'"
   ```

---

## 相框远程控制脚本

```bash
./scripts/frame-ctl.sh connect           # 自动读取当前相框 IP 并连接无线 ADB
./scripts/frame-ctl.sh brightness 120    # 调节亮度 (0~255)
./scripts/frame-ctl.sh screen-off        # 息屏
./scripts/frame-ctl.sh screen-on         # 亮屏
./scripts/frame-ctl.sh reload            # 重新加载监控看板
./scripts/frame-ctl.sh uhale             # 重新启用并切回原厂 Uhale 相框
./scripts/frame-ctl.sh kiosk             # 切回纯监控屏模式
./scripts/frame-ctl.sh screenshot        # 截取当前相框画面
```

*(也可手动指定 IP：`FRAME_IP=192.168.x.x ./scripts/frame-ctl.sh brightness 80`)*

---

## 项目结构

```text
desk-hub/
├── server.js                 # Node.js 零依赖采集与 HTTP 服务
├── package.json
├── public/                   # 1280×800 ES5 + Canvas 2D 相框前端看板
│   ├── index.html
│   ├── style.css
│   └── app.js
├── menubar/                  # 原生 SwiftUI macOS 状态栏应用
│   ├── DeskHubMenu.swift
│   └── build.sh
└── scripts/
    ├── gui-apps.swift        # 原生 AppKit 应用名与图标提取工具
    ├── frame-ctl.sh          # 相框 ADB 远程控制脚本
    ├── install.sh            # 一键编译与自启安装脚本
    └── uninstall.sh          # 一键卸载脚本
```

---

## License

[MIT](./LICENSE)
