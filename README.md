# 窗口置顶 (WindowTopper)

一个轻量级的多窗口置顶工具，**免安装、单文件**，Windows 10/11 双击即用。

## 功能

- 把任意窗口置顶（保持在最前）
- **置顶守护**：自动维持置顶状态，被其他窗口遮挡时自动抬升
- **实时缩略图**（DWM 缩略图）：列表右侧预览 + 网格视图
- **瞄准选窗**：点击任意窗口直接选中
- 窗口重启后按「标题 + 进程名」自动重连置顶
- 系统托盘图标（关闭窗口自动隐藏到托盘）
- 配置自动保存（`windowtopper.config.json`，保存在 EXE 同目录）
- 列表 / 网格视图切换

## 下载

- **直接运行**：下载 [`dist/WindowTopper.exe`](dist/WindowTopper.exe)（单文件，无需安装）
- **压缩包**：下载 [`dist/WindowTopper-v1.0.zip`](dist/WindowTopper-v1.0.zip)（含 EXE + README）

> 要求：Windows 10 / 11（.NET Framework 4.8 与 Windows PowerShell 5.1 系统内置）

## 使用

1. 双击 `WindowTopper.exe`
2. 在列表里勾选要置顶的窗口（或双击切换）
3. 右侧实时预览选中的窗口
4. 可切换到网格视图，或用「瞄准选窗」直接点选任意窗口
5. 关闭窗口会隐藏到托盘；右键托盘图标 → 退出 才真正退出

## 从源码构建

需要 Windows 自带的 .NET Framework 4.8 编译器（`csc.exe`，无需安装 SDK）和 PowerShell 5.1。

```powershell
.\build.ps1
```

输出：`dist\WindowTopper.exe`

## 兼容性

- Windows 10 / 11（推荐）
- Windows 8.1 基本可用（需 .NET Framework 4.8 + WMF 5.1）
- Windows 7 需手动安装 .NET Framework 4.8 + PowerShell 5.1
- 各种分辨率、DPI（100%~200%）自适应

## 已知限制

- 全屏独占游戏、UAC 安全桌面无法被置顶盖过
- 最小化的窗口不会被自动恢复

## 关于 SmartScreen / 代码签名

发布版使用**自签名证书**签名。在其他电脑上首次运行可能仍会看到
「Windows 已保护你的电脑」提示（发布者未知），点「更多信息 → 仍要运行」即可。
也可以从源码自行构建。

## 图标

鲸鱼图标源自 DeepSeek Harness 的 whale widget 资源，仅用于个人工具演示。

## License

MIT
