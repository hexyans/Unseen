<p align="center">
  <img src="Resources/AppIcon.svg" width="92" height="92" alt="Unseen 薄荷猫">
</p>

<h1 align="center">Unseen</h1>

<p align="center">
  <strong>把灵感留在手边。</strong><br>
  在 Mac 上截图、钉图、录屏，随时找回复制过的内容。
</p>

<p align="center">
  <a href="https://github.com/HexYans/Unseen/releases/latest"><strong>下载最新版</strong></a> ·
  <a href="https://unseen.hexyans.com/">官网</a> ·
  <a href="https://github.com/HexYans/Unseen/releases/download/v1.6.3/Unseen-v3-1080p.mp4">下载有声短片（60 秒）</a>
</p>

<p align="center">
  <a href="https://github.com/HexYans/Unseen/releases/download/v1.6.3/Unseen-v3-1080p.mp4">
    <picture>
      <source media="(prefers-reduced-motion: reduce)" srcset="docs/cover.webp">
      <img src="docs/unseen.webp" width="800" alt="一分钟看 Unseen 如何找回照片、标注截图、录制操作和排列窗口。点击下载 1080p 有声版。">
    </picture>
  </a>
</p>

## 安装

Unseen 支持 **macOS 14 及以上版本**。Apple Silicon 和 Intel Mac 使用同一个安装包。

从 [GitHub Releases](https://github.com/HexYans/Unseen/releases/latest) 下载 `.dmg`，打开后把 **Unseen** 拖入「应用程序」。启动后，点击菜单栏里的薄荷猫就能找到各项工具。

## 试试这几个操作

### 把参考图钉在文稿旁边

按 `⌥ A` 框选图片，可以先画箭头、加文字，再按 `T` 把选区置顶。在钉图上滚动可以缩放，按住 `⌘` 滚动可以调节透明度。只想复制时按空格，想保存为文件时按回车。

### 找回之前复制的内容

按 `⌘ P` 打开剪贴板历史，输入关键词搜索文字、图片或文件。用方向键选择，按回车粘贴到原来的应用。不打开历史面板时，按 `⇧ ⌘ P` 可直接钉住最近的图片。

### 截下整篇文章

按 `⌥ Z` 框选正文，手动滚动或开启自动滚动，在旁边的预览里检查拼接结果。已经用 `⌥ A` 框好了区域，也可以直接按 `S` 转成长截图。

### 录一段带讲解的操作

按 `⌥ Q` 选择录制范围，分别设置系统声音和麦克风，按回车开始录制。菜单栏会显示计时。录制或暂停时，即使切到其他应用，单按回车也会停止并保存。也可以再按一次 `⌥ Q` 停止。视频默认保存为 MP4，麦克风录制需要 macOS 15 或更高版本。

### 让两个窗口并排

按住 `Control`，移动指针选择左半屏或右半屏，松开即可放置。要让窗口居中，将指针移到圆心后松开。若在圆心停留 0.6 秒，预览会切换为「最大化」，此时松开即可放大窗口。

需要精确尺寸时，按 `⌘ O`，输入 `960*540` 后回车。尺寸以点为单位，包含标题栏。

### 临时遮挡所有屏幕

按 `⌥ ⇧ P` 或选择菜单栏中的「开启隐私屏保」。壁纸会盖住所有显示器，普通按键、点击和滚动不会操作下面的窗口。再次按快捷键退出，备用退出键是 `⌃ ⌥ ⇧ ⌘ P`。在「设置 → 隐私 → 隐私屏保」打开「退出时验证身份」后，两种退出方式都需要通过 Mac 的系统验证。取消验证会继续遮挡。验证默认关闭。

三张内置壁纸会按显示器比例自动选择，也可以预览后指定一张，或导入自己的图片。导入时会在本机保存一份副本，换图会替换上一份副本。偏好备份不包含图片或源文件路径，自定义壁纸在备份中会回到自动适配。

屏保期间默认隐藏指针、防止空闲休眠并保持屏幕常亮，可分别关闭。后台任务可以继续，正在进行的整屏录制可能录到壁纸。隐私屏保用于防窥和防误操作，无法替代系统锁屏。强制退出应用会移除遮挡，系统界面或显示器接入瞬间仍可能显示其他内容。

## 常用快捷键

| 操作 | 默认快捷键 |
| --- | --- |
| 区域、窗口、固定尺寸、全屏截图 | `⌥ A`、`⌥ S`、`⌥ D`、`⌥ F` |
| 直接复制指针所在的窗口或屏幕 | `⌥ X`、`⌥ C` |
| 长截图、录屏 | `⌥ Z`、`⌥ Q` |
| 识别文字、取色、截图美化 | `⌥ W`、`⌥ E`、`⌥ V` |
| 剪贴板历史、钉住最近的图片 | `⌘ P`、`⇧ ⌘ P` |
| 开启或退出隐私屏保 | `⌥ ⇧ P` |
| 调整窗口大小、放置窗口 | `⌘ O`、按住 `Control` |

`⌥` 是 Option，`⌘` 是 Command，`⇧` 是 Shift。如果常用应用的打印或打开快捷键发生冲突，可在「设置 → 快捷键」里更换或清除绑定。

## 权限与隐私

- **屏幕录制**用于截图和录屏。首次使用时，按系统提示在「系统设置 → 隐私与安全性」中授权。
- **辅助功能**用于自动粘贴、自动滚动、调整其他应用的窗口和隐私屏保的键鼠拦截。无法拦截输入时不会开启屏保。未授权时，仍可从历史面板复制内容，也可以手动滚动截长图。
- **剪贴板历史**可在「设置 → 隐私」里排除指定应用，也可以开启「始终忽略已知密码管理器」。
- **照片**仅在使用相册导入功能时需要。选好监听文件夹后，Unseen 会把其中新增的图片和视频添加到 macOS「照片」。

## 从源码运行

安装 Xcode 或 Command Line Tools，使用 Swift 6 在仓库根目录运行 `swift run Unseen`。

开发时可先运行 `swift test`，再用 `python3 Scripts/test-offscreen.py` 做离屏检查。测试范围、界面比对和打包步骤见[开发与发布指南](docs/DEVELOPMENT.md)，各版改动见[更新记录](CHANGELOG.md)。

应用图标的源文件是 [AppIcon.svg](Resources/AppIcon.svg)。修改后运行 `swift Scripts/generate-icon.swift`，再将生成的 `Resources/AppIcon.icns` 与源文件一起提交。

[MIT 许可证](LICENSE)
