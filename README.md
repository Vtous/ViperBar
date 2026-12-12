# ViperBar

专为 macOS（Apple Silicon）打造的 **Razer Viper V2 Pro（雷蛇毒蝰 V2 专业版）** 原生轻量菜单栏控制工具，零外部依赖，直接通过 macOS 原生 `IOKit` USB HID 协议与 2.4GHz 接收器（`0x1532:0x00a6`）或有线模式（`0x1532:0x00a5`）通信。

## 主要功能

- **顶部菜单栏实时显示电量**：鼠标图标 + 电量百分比，自动适配浅色 / 深色模式，不占 Dock 栏。
- **低电量红色警示**：电量低于 **20%** 时菜单栏小鼠标图标自动变红，并发送 macOS 系统低电通知（阈值可调：20% / 15% / 10% / 关闭，并同步写入鼠标红灯阈值）。
- **DPI 快捷切换 & 自定义**：支持 `400–8000` 常用预设一键切换，以及 `100–30000` 任意自定义 DPI（支持 `X,Y` 独立数值）。
- **回报率 & 自动休眠设置**：支持 `1000Hz / 500Hz / 125Hz` 回报率与 `1–15 分钟` 休眠时间调节。
- **开机自启**：内置 LaunchAgent 开机自启开关。

## 系统要求

- macOS 13.0+（Apple Silicon M1/M2/M3/M4）
- Razer Viper V2 Pro（2.4GHz HyperSpeed 无线接收器或 USB 有线）

## 快速安装（直接下载运行）

1. 在右侧 **Releases** 下载 `ViperBar-v1.0.0-macOS-arm64.zip` 并解压。
2. 将 `ViperBar.app` 拖入 `/Applications`（应用程序）文件夹。
3. 首次打开若 macOS 提示「无法验证开发者」，在终端执行一次：
   ```bash
   xattr -cr /Applications/ViperBar.app
   ```
4. 打开 `ViperBar`，点开右上角菜单勾选 **「开机自启」** 即可。

## 从源码构建

```bash
bash build.sh      # 编译并生成 ViperBar.app
bash install.sh    # 安装到 /Applications、配置开机自启并启动
```

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 开源。任何基于本项目的修改或衍生作品在发布时均须遵循相同的 GPL-3.0 协议开源。
