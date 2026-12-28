# 官网发布同步

VPS 上的 `unseen-release.timer` 每 5 分钟读取一次 GitHub 的最新正式版。发布时照常在 GitHub Releases 上传 `Unseen-X.Y.Z.dmg`，用 `vX.Y.Z` 打标签并设为最新版即可。只在本机运行 `Scripts/release.sh` 不会触发官网更新。

同步程序用 Python 3.11 及以上版本的标准库运行。版本有变化时，它会在内存中分段读取 GitHub 上的安装包，确认 SHA-256 与发布附件一致，再一次性替换 `website/download/index.html`。未发布的草稿、预发布版、版本回退和不完整的附件都不会覆盖现有下载页。

安装包由 GitHub 托管。服务使用 `--prune`，仅在确认公网下载页已切换后清理 `website/download/` 下版本号更低的 `Unseen-X.Y.Z.dmg` 普通文件。符号链接、GitHub 历史版本及本地 `dist/` 均保留。

## 维护

- 在本地项目根目录执行 `python3 Scripts/website/sync_release.py`，可将本地下载页更新到最新版。重新部署网站前先同步，以免旧页面短暂覆盖线上版本。
- 更改下载页的版本文字、链接格式或校验值标签时，同步调整 `render()` 的匹配规则。匹配失败会保留原页面并记录错误。
- 服务器上的 `Scripts/website/` 与 `website/` 并列，只有后者公开。服务以不可登录的 `unseen-release` 账号运行，下载目录需要允许同名组写入。更新服务文件后将其安装至 `/etc/systemd/system/` 并运行 `systemctl daemon-reload`。

```sh
systemctl list-timers unseen-release.timer
systemctl start unseen-release.service
journalctl -u unseen-release.service -n 30 --no-pager
```
