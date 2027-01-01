<p align="center">
  <img src="Resources/AppIcon.svg" width="92" height="92" alt="Unseen">
</p>

<h1 align="center">Unseen</h1>

<p align="center">
  免费开源的 macOS 菜单栏工具。把截图、本地智能打码、长截图、钉图、录屏、剪贴板历史、窗口管理与隐私屏保收进一个原生应用；纯 Swift 6 编写，零第三方依赖，数据完全留在本地。
</p>

<p align="center">
  <a href="https://github.com/HexYans/Unseen/releases/latest"><strong>下载最新版</strong></a> ·
  <a href="https://unseen.hexyans.com/">官网</a> ·
  <a href="https://github.com/HexYans/Unseen/releases/download/v1.6.3/Unseen-v3-1080p.mp4">60 秒有声演示</a> ·
  <a href="CHANGELOG.md">更新记录</a>
</p>

<p align="center">
  macOS 14+ · Apple Silicon &amp; Intel 通用包 · Swift 6 · MIT
</p>

<p align="center">
  <a href="https://github.com/HexYans/Unseen/releases/download/v1.6.3/Unseen-v3-1080p.mp4">
    <picture>
      <source media="(prefers-reduced-motion: reduce)" srcset="docs/cover.webp">
      <img src="docs/unseen.webp" width="800" alt="Unseen 演示：找回照片、标注截图、录制操作与排列窗口。点击下载 1080p 有声版。">
    </picture>
  </a>
</p>

## 功能一览

### 截图、标注与美化

- 覆盖区域、窗口（ScreenCaptureKit）、多窗、固定尺寸、全屏、延时和即时复制到剪贴板。
- 框选后按 `1–9、0` 依工具栏顺序切换前十个可见标注工具，按空格复制、回车保存、`T` 置顶钉图、`S` 转长截图；未框选时按 `F` 选全屏。
- 内置圆角与浅/深色阴影美化、本地 OCR 文字识别、取色器与最近颜色。

### 本地智能打码

- 支持框选后点击主工具栏「智能打码」手动识别，或在「设置 → 截图 → 区域截图 → 框选行为」开启自动进入打码预览（默认关闭）。
- 全离线本机查找敏感文字（电话、邮箱、账号、验证码）、人脸、条码及微信、QQ、Telegram 的头像、昵称与会话标题。
- 预览中可点击取消或恢复单块遮挡、拖动补遮、应用后 `⌘ Z` 整批撤销，仅按已预览画面导出。

### 长截图与钉图

- 支持手动滚动或自动滚动拼接长截图，旁侧实时预览拼接结果。
- 任意截图或最近复制的图片（`⇧ ⌘ P`）可一键置顶浮在窗口上方，滚轮缩放、`⌘` + 滚轮调节透明度。

### 录屏与演示

- 选区或全屏录制 MP4，独立控制系统声音与麦克风（麦克风录制需 macOS 15+）；录制或暂停时跨应用单按回车即可停止并保存。
- 录屏异常中断且存在可播放片段时，可在 1 小时内从菜单栏或「截图」菜单选择「恢复上次录屏」，逾期会自动清理。
- 配套摄像头画中画（`⌥ T`，可拖动与缩放）和屏幕按键显示（`⌥ R`）。

### 剪贴板历史与相册

- 基于 SQLite 本地持久化，支持全量搜索文字、图片与文件，快捷面板方向键选择、回车直接粘贴回原应用。
- 支持按来源应用排除记录，并可开启「始终忽略已知密码管理器」。
- 可设置监听文件夹，将新增图片和视频自动导入 macOS「照片」。

### 窗口管理与隐私屏保

- 按住 `Control` 移动指针快速分屏，移到圆心松开居中、停留 0.6 秒松开最大化；按 `⌘ O` 输入 `宽*高`（如 `960*540`，以点为单位）精确调整窗口尺寸。
- 按 `⌥ P` 用壁纸遮挡所有显示器并拦截普通键鼠输入，后台任务继续运行；支持三张内置比例适配壁纸与自定义图片导入，可选开启退出时系统身份验证（备用退出键 `⌃ ⌥ ⇧ ⌘ P`）。

## 安装

- 系统要求：**macOS 14 及以上版本**（麦克风录制需 macOS 15+），Apple Silicon 与 Intel Mac 共用同一个通用 `.dmg`。
- 从 [GitHub Releases](https://github.com/HexYans/Unseen/releases/latest) 或[官网](https://unseen.hexyans.com/)下载 `.dmg`，将 **Unseen** 拖入「应用程序」后启动，点击菜单栏里的薄荷猫即可使用。
- 首次启动默认使用深色「港湾」主题，可在「设置 → 外观」切换配色或跟随系统。

## 快捷键速查

| 操作 | 默认快捷键 |
| --- | --- |
| 区域、窗口、固定尺寸、全屏截图 | `⌥ A`、`⌥ S`、`⌥ D`、`⌥ F` |
| 直接复制指针所在的窗口、屏幕 | `⌥ X`、`⌥ C` |
| 长截图、录屏 | `⌥ Z`、`⌥ Q` |
| 识别文字、取色、截图美化 | `⌥ W`、`⌥ E`、`⌥ V` |
| 按键显示、摄像头画中画 | `⌥ R`、`⌥ T` |
| 剪贴板历史、钉住最近的图片 | `⌘ P`、`⇧ ⌘ P` |
| 调整窗口大小、快捷放置窗口 | `⌘ O`、按住 `Control` |
| 开启或退出隐私屏保 | `⌥ P`（备用退出 `⌃ ⌥ ⇧ ⌘ P`） |

`⌥` = Option，`⌘` = Command，`⇧` = Shift，`⌃` = Control；所有快捷键均可在「设置 → 快捷键」里修改或清除。

## 权限与本地隐私

Unseen 所有采集、识别、打码与剪贴板存储均在本机完成，不上传内容。

- **屏幕录制**：用于截图和录屏，首次使用时按系统提示在「系统设置 → 隐私与安全性」中授权。
- **辅助功能与输入监控**：辅助功能用于自动粘贴、自动滚动和调整其他应用窗口；隐私屏保拦截键鼠输入同时需要辅助功能和输入监控权限。未授权时仍可从历史面板手动复制和手动滚动截长图，隐私屏保不会开启。隐私屏保用于防窥和防误触，不能替代系统锁屏。
- **照片**：仅在使用监听文件夹自动导入功能时申请，用于将新增图片和视频添加到 macOS「照片」。
- **麦克风**：仅在开启录屏麦克风采集时申请（需 macOS 15 或更高版本）。

## 从源码运行与开发

- 安装 Xcode 或 Command Line Tools（Swift 6）。仓库零第三方依赖，在根目录执行 `swift run Unseen` 即可运行。
- 常规验证：`swift test`、`python3 Scripts/test-offscreen.py`。详细测试、画面比对和打包流程见[开发与发布指南](docs/DEVELOPMENT.md)，版本历史见[更新记录](CHANGELOG.md)。
- 应用图标源文件为 [Resources/AppIcon.svg](Resources/AppIcon.svg)，修改后运行 `swift Scripts/generate-icon.swift` 重新生成 `Resources/AppIcon.icns`。

[MIT 许可证](LICENSE)
