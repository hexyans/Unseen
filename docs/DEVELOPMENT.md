# 开发与发布

在 macOS 14 或更新版本的 Mac 上使用 Swift 6 和 Python 3。制作安装包需要完整的 Xcode 和 `actool`。合成音视频用例还需要 `ffmpeg`。

多个对话并行开发时，先阅读[协作指南](COLLABORATION.md)，确认任务范围、工作目录和交接记录。

## 验证改动

在仓库根目录执行常规检查。

```sh
swift test
python3 Scripts/test-offscreen.py
python3 Scripts/test-release.py -v
bash Scripts/release.sh --dry-run
```

- Swift 测试使用临时目录、独立的偏好域、内存剪贴板替身和测试数据库。覆盖历史去重、持久化、清理、设置迁移、钉图、相册、截图、录屏和多屏几何。
- 离屏脚本只运行指定的离屏测试组，并在 `.build/selftest` 中以 `-DUNSEEN_SELFTEST` 单独构建（正式 `swift build -c release` 不包含自测与探针代码）。每次运行的日志、渲染图和各组数据目录位于脚本打印的 `.build/offscreen-*` 下。不要单独设置 `UNSEEN_OVERLAY_TEST=1` 来做离屏验证，完整自测包含交互和真实采集。
- 默认的 `settings-architecture-offscreen` 组会检查快捷键录制器。可用 `python3 Scripts/test-offscreen.py hotkey-recorder-offscreen` 单独验证录入、取消和清除。测试把合成按键直接交给录制器，不显示窗口或向系统发送按键。
- 发布脚本测试在临时副本中模拟系统工具，检查构建失败、版本冲突、并发修改、内容校验、回滚和旧包保留。
- `--dry-run` 打印下一个版本及目标路径。它不会构建应用、挂载镜像或写入版本号。

需要验证优化构建、音视频混合、录像中断恢复和视频导入时，运行以下两条命令。录屏样本由色块和音调生成。

```sh
swift test -c release
python3 Scripts/test-offscreen.py --release --media
```

### 与改动前的输出比对

在修改前运行一次离屏脚本，记下输出目录。修改后将下面的路径换成该目录，尽量保持 macOS、字体、显示环境和测试选项一致。

```sh
python3 Scripts/test-offscreen.py --compare-to .build/offscreen-BASELINE
```

可在命令末尾追加一个或多个测试组，例如 `capture-offscreen window-crop-offscreen`。脚本逐字节比较各组输出目录中的 PNG 和 plist。文件新增、缺失或内容变化都会返回失败，并列出对应文件名。日志、媒体样本和临时数据库不参与比对。

出厂偏好的兼容性样本在 [Defaults-1.6.4.plist](../Tests/UnseenTests/Fixtures/Defaults-1.6.4.plist)。有意调整默认值时，请同时审查兼容性测试和更新记录。离屏测试无法验证真实的权限弹窗、外部应用接收粘贴、物理音视频设备或不同硬件上的显示效果。

## 代码入口

| 要改动的功能 | 主要入口 |
| --- | --- |
| 启动和依赖装配 | `AppDelegate.swift`、`App/AppContainer.swift`、`App/AppProbes.swift` |
| 全局动作和菜单 | `App/AppCommandRouter.swift`、`App/AppActions.swift`、`App/AppStatusItem.swift`、`AppMenu.swift`、`Settings/ShortcutProfile.swift` |
| 通用偏好、业务偏好及设置界面 | `AppSettings.swift`、`Settings/Groups/`、`Settings/PreferenceDefaults.swift`、`Settings/PreferenceBackup.swift`、`Views/Settings/` |
| 剪贴板与历史 | `PasteboardMonitor.swift`、`PasteboardWriter.swift`、`AppModel.swift`、`History/ClipboardStore.swift`、`History/HistorySelection.swift`、`Database.swift`、`Permissions/PermissionState.swift` |
| 钉图与相册 | `Pinboard.swift`、`PinStore.swift`、`Album/AlbumModel.swift`、`AlbumStore.swift`、`FolderWatcher.swift`、`WatchedFolder.swift` |
| 采集、窗口和标注 | `Capture/CaptureCoordinator.swift`、`Capture/ScreenCapture.swift`、`Capture/WindowPicker.swift`、`Capture/AnnotationRenderer.swift` |
| 即时截图与截图交付 | `Capture/InstantCaptureSession.swift`、`Capture/CaptureDeliveryService.swift` |
| 长截图确认、采样和拼接 | `Capture/ScrollCaptureSession.swift`、`Capture/ScrollCaptureController.swift`、`Capture/ScrollCapture.swift` |
| 选区提交、全屏与窗口采集 | `Capture/RegionCaptureSession.swift`、`Capture/DirectCaptureSession.swift` |
| 文件导出与录屏会话、恢复 | `Capture/ScreenshotExport.swift`、`Capture/CaptureFileName.swift`、`Capture/Recorder/RecordingSession.swift`、`Capture/Recorder/RecordingRecovery.swift` |
| 多屏坐标和窗口放置 | `DisplayCoordinates.swift`、`Capture/WindowList.swift`、`WindowPlacementLayout.swift`、`WindowResizeService.swift` |

各业务设置组由 `AppSettings` 持有。新增偏好时同步维护分组的初始化及 `reload()`，导入与重置必须原地更新，保持已有绑定和回调有效。

表中路径相对于 [Sources](../Sources)。新增快捷键时同步检查出厂值、存储键、菜单显示、冲突检测和注册动作。调整数据库写入时，保留旧记录 ID，钉图和相册会引用这些 ID。

### 模块职责与并发

Unseen 目前使用一个 Swift 可执行目标。模块通过初始化参数和回调传递所需依赖。新增功能时，先确定谁拥有状态、谁负责结束任务。

- `AppDelegate` 处理应用生命周期，`AppContainer` 装配依赖。`AppCommandRouter` 统一菜单、全局快捷键和界面命令。按住、松开和取消窗口定位是一次操作的不同阶段。
- `AppModel` 负责监听和跨功能操作。`ClipboardStore` 管理历史读写和图像缓存，`HistorySelection` 管理筛选与选择。`AlbumModel` 负责相册索引及照片保存状态，`PermissionState` 负责辅助功能授权状态。
- `CaptureCoordinator` 管理入口、焦点、覆盖层和反馈。选区、直接截图、即时截图、长截图和录屏会话分别持有各自的状态。会话结束或选区重建后，旧回调不能关闭新编辑器或发布旧结果。
- `CaptureDeliveryService` 在主线程确定保存格式、目录、装饰和拷贝策略。`ScreenshotEncoder` 在独立的串行 actor 内处理圆角、阴影和编码，按交付目标生成不可变的 `ScreenshotExport`。同一次保存与拷贝共享 PNG，钉图只渲染，OCR 使用未装饰的图像。
- 等待输出返回后，主线程核对任务和选区，再执行文件发布、剪贴板写入或钉图。普通保存成功后才拷贝，即时截图先拷贝再尝试附加保存。`EditorCopySession` 从取图开始管理“拷贝并继续编辑”，新请求会取消旧请求。选区变化时立即更新修订号，移回原位也不能恢复旧请求。长图拷贝还要核对选区与采样范围是否一致，并检查采样代次。

调整交付或并发逻辑时，先用合成图像检查颜色、透明度、DPI、保存顺序和取消行为。长图用例在后台导出时检查主线程能否继续执行任务。其耗时随机器和负载变化。数据库和磁盘操作应分别测量，避免把编码耗时计入文件写入。

```sh
swift test --filter 'CaptureDeliveryTests|ScreenshotEncodingTests|CaptureExportTests|RegionCaptureSessionTests|ScrollCaptureSessionTests'
python3 Scripts/test-offscreen.py --compare-to .build/offscreen-BASELINE window-crop-offscreen capture-offscreen settings-architecture-offscreen
```

## 本机测试安装

每次合并后，由主对话在用户的 Mac 上完成。使用已核实的主线脚本。先运行 `git fetch origin main`，若当前目录的脚本与 `origin/main` 不同，改用最新主线的干净临时 worktree。将 `P` 替换为已合并的 PR 号。

```sh
MERGED="$(gh pr view P -R github.com/hexyans/Unseen --json mergeCommit --jq '.mergeCommit.oid')"
python3 Scripts/install-local.py "$MERGED" --no-restart
```

- 需要完整 Xcode、可写的应用目录、已签名的 `/Applications/Unseen.app` 和同一签名身份的私钥。脚本在本机串行运行，确认最新远端主线包含该合并提交，从独立 Git 快照执行 `python3 Scripts/test-offscreen.py --release`。只使用主线的源码、图标和原始 `Info.plist`，不写版本号、构建号或 `dist`。
- 旧版备份保存在 `~/Library/Application Support/Unseen Local Backups/`。解压比对、签名和身份检查通过后才原子交换两个应用。替换前后均核对远端主线。替换后校验失败时，仅当应用仍是本次安装的副本才尝试换回原版。主线变化时用同一个合并提交重新执行，不能用旧构建覆盖新版。
- 核实输出的安装提交、版本、构建号、可执行文件摘要和备份。若中断，先核对现有应用、备份和备份目录中本次保留的 `.stage-*` 暂存目录。保留原签名，不降级为临时签名，不用发布脚本补救。
- 合并后自动安装时使用 `--no-restart`，保留当前的编辑和录屏。脚本仍会完成构建、校验、备份和替换，跳过进程识别和重启。应用仍在运行时，提醒用户退出重开以使用新版。
- 手动安装时，省略 `--no-restart` 会启用脚本默认的重启行为。脚本在替换前识别安装路径下正在运行的 Unseen，安装成功后请求原进程正常退出，等它退出再打开新版并核对进程。原先关闭或已自行退出时保持当前状态。安装失败或回滚不重启，其他目录下的副本不受影响。
- 正常退出也可能结束正在进行的录屏或编辑。若原进程拒绝退出、超时或新版未能启动，脚本会单独报告重启失败，保留已验证的安装，不强制结束进程。

修改安装流程时运行 `python3 Scripts/test-install-local.py -v` 和 `python3 Scripts/test-agent.py -v`。安装测试仅使用临时目录，签名和替换使用测试替身。

## 版本与打包

[Resources/Info.plist](../Resources/Info.plist) 是版本号和构建号的来源。开发提交按功能拆分，未发布内容放在 [更新记录](../CHANGELOG.md) 顶部。准备发布前检查 `git status --short --branch` 和 `git diff --check`，确认构建所用源码与要发布的提交一致。

**以下命令会写入版本号并替换本地构建产物。** 默认将补丁号和构建号分别加一。指定 `VERSION=x.y.z` 可以选择更高的版本。第一次验证打包流程时，可在单独的源码副本中运行并保留全部旧镜像。

```sh
KEEP_DMGS=0 bash Scripts/release.sh
```

1. 脚本在 `dist` 中加锁，在独立目录准备版本、构建通用程序并签名。可用 `CODESIGN_IDENTITY` 选择证书。若回退到临时签名，安装后可能需要重新授权。
2. 脚本创建 DMG，以只读方式挂载到私有挂载点，核对卷名、应用、签名、版本、可执行文件、图标和 `Applications` 链接。它会拒绝同名镜像，并检查构建期间源码版本文件是否被编辑。
3. 成功后检查 `dist/Unseen.app`、`dist/Unseen-<版本>.dmg` 和输出的 SHA-256。默认保留新镜像与最近修改的两个旧版本包，`KEEP_DMGS=0` 关闭清理。
4. 审阅版本文件差异，把更新记录中的待发布内容归入新版本，再提交并为对应提交打 `vX.Y.Z` 标签。脚本不会自动提交、打标签、上传或公证。

正常失败时脚本会尝试恢复旧应用，撤回本次创建的镜像。若恢复失败或进程被强制终止，先检查日志和 `dist/.release.*` 下的 `previous.app`、`original.plist`，确认没有构建在运行后再处理遗留的 `dist/.release-lock`。撤销已共享的代码变更时优先使用 `git revert`，按依赖关系从新到旧回退并重新运行检查。
