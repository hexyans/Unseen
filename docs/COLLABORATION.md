# 多对话协作

按 [AGENTS.md](../AGENTS.md) 执行。主对话默认负责协调与实现，可把互不重叠的任务分给其他执行者。主对话还负责跟进检查、调用独立审查者和合并。GitHub Actions 负责运行检查和可选的看板同步。对话中断后，由接手的对话核对进度并继续。

## 如何分派

1. 先查重。没有匹配任务时，按「开发任务」表单写明可观察的目标、允许修改的路径、依赖和验收，用 `gh issue create -R github.com/hexyans/Unseen --title "任务标题" --body-file /tmp/issue.md` 建单。可用父 Issue 汇总子任务，用 [Blocked by](https://docs.github.com/en/issues/tracking-your-work-with-issues/using-issues/creating-issue-dependencies) 表示真正的前置依赖。仅在正文引用编号不会创建依赖。
2. 同一文件在同一轮只交给一个写入者。例如截图选区和快捷键可以并行开发，但若都要注册离屏用例，先约定谁修改 `OverlaySelfTest.swift`，另一个任务等前者合入后再接线。公共接口先约定签名和兼容行为。
3. 在 Issue 上分配唯一会话短名。确认依赖解除、没有其他写入者后才认领。面向公开仓库的报告和测试都使用合成数据。分支仅保留已提交内容，新目录不会继承原工作区的未提交文件。

## 使用 Scripts/agent

需要 Python 3.9+、Git 2.31+、支持 `gh api --slurp` 的 [GitHub CLI](https://cli.github.com/) 和指向同一个 GitHub.com 仓库的 origin 拉取与推送地址。脚本以 origin 为准，目标分支为 `main`。用 `gh auth status` 检查当前账号，操作工作流文件还需相应写入权限。命令在仓库内执行，下列编号、会话名和临时路径仅作示例。实际操作用各任务独立的临时目录。

| 命令 | 结果 |
| --- | --- |
| `Scripts/agent status` | 列出本机 worktree 和远端开放的 Issue、PR |
| `Scripts/agent start 41` | 只读查看 Issue、分派和关联 PR 上的交接 |
| `Scripts/agent claim 41 --session crop-a` | 从远端 main 创建固定分支，登记写入者，打印新工作目录 |
| `Scripts/agent sync 41 --session crop-a --body-file /tmp/pr-41.md` | 推送已经提交的改动。首次用说明文件创建草稿 PR，自动补充单独一行 `Closes #41` |
| `Scripts/agent handoff 41 --session crop-a --to crop-b --note-file /tmp/note-41.md` | 把已同步的提交和交接说明登记给下一会话，旧会话停止写入 |
| `Scripts/agent resume 41 --session crop-b` | 校验交接与远端 SHA，优先复用已有的干净 worktree |
| `Scripts/agent review 41` | 只读输出 Issue、PR、评论和待审 diff |
| `Scripts/agent finish 41 --session crop-b` | 确认两项 CI 成功，转为待审并在 Issue 留下链接，不合并 |

认领和接手后进入命令打印的目录再开发。默认在主工作目录旁创建同级目录，也可以用 `--worktree <空目录路径>` 指定新位置。先核对变更，按文件提交，再运行 sync。首次 PR 说明可参考 [PR 模板](../.github/pull_request_template.md)。后续 sync 只推送新提交，更新说明用 `gh pr edit 43 -R github.com/hexyans/Unseen`。交接文件写清已完成、决定理由、验证结果、风险、阻塞和下一步。两个说明文件均放在仓库外，内容会原样公开，先检查再发布。

### 从草稿到合并

下例中 Issue 是 #41，关联的 PR 是 #43。以实际返回的编号为准。

1. 用 `Scripts/agent review 41` 读取上下文和差异。用 `gh pr view 43 -R github.com/hexyans/Unseen --json baseRefName,baseRefOid,headRefName,headRefOid,isCrossRepository` 取得两个完整 SHA，确认 `isCrossRepository` 为假且 `codex/issue-41` 指向 `main`。若任务分支未包含最新主线，先按第 3 步更新。记录基准提交和待审提交。将任务目标、验收条件和提交范围交给未参与实现的审查者独立核查，同时运行 `gh pr checks 43 -R github.com/hexyans/Unseen --watch`。
2. 协调者在 PR 记录审查结论、两个 SHA、阻塞项和漏测。共享账号时，[作者不能批准自己的 PR](https://docs.github.com/en/pull-requests/how-tos/review-pull-requests/approving-a-pull-request-with-required-reviews)。可用下列命令提交带 SHA 的评论式审查。`HEAD_SHA` 取审查时记录的完整提交号。评论不能替代仓库保护要求的批准。

   ```sh
   gh api --hostname github.com repos/hexyans/Unseen/pulls/43/reviews -f event=COMMENT \
     -f commit_id="$HEAD_SHA" -F body=@/tmp/review-43.md
   ```

3. 检查和独立审查都通过后，当前写入者运行 `Scripts/agent finish 41 --session crop-b`。协调者核实待审状态和新增检查，复查依赖、路径提示及审查意见。用 `git fetch origin main` 刷新主线，比对 `origin/main`、PR 基准与已审基准，再核对 PR 最新提交与已审提交。主线前进时，在任务目录合入最新主线并同步。若有意外推送，先核实写入者。任一提交变更都重新测试和审查。
4. 条件全部满足，协调者执行 `gh pr merge 43 -R github.com/hexyans/Unseen --merge --match-head-commit "$HEAD_SHA"`。该参数只锁定 PR 提交，合并前仍需即时核对主线。合并后确认合并提交已进入 `origin/main` 且 #41 已关闭。保留其他对话的分支和工作目录。

### 出现异常时

- **重复认领**　远端通过 [创建固定引用](https://docs.github.com/en/rest/git/refs#create-a-reference) 决定首次认领。失败或超时后回读 Issue 和分支。若分支已创建但未登记，先由协调者核对认领者和 SHA，保留分支。不要删分支重试。
- **已登记但目录创建失败**　同一会话用 resume 和可写的 `--worktree` 位置恢复。已有目录脏、提交不符或原会话未停止时，先保留工作并协调，不能自动覆盖。依赖在开发中出现时，可以同步草稿和交接，解除阻塞后再转为待审。
- **接手中断**　先运行 start 和 `git worktree list`。Issue 中最新一条受信协作者的分派记录决定会话名，交接附带的提交必须和远端一致。交接评论只发到 PR 时，先核实 Issue 是否更新。会话名是共享账号下的约定，无法阻止有写权限的人直接操作 Git。
- **并行推送**　同步只允许远端提交为本地提交祖先的快进，并按远端原 SHA 进行比较更新。失败时检查差异、分派和依赖。协调者在 PR 记录已审 SHA，合并前再次核对主线、最新提交和检查结果。

## GitHub 自动化

| 检查 | 行为 |
| --- | --- |
| Unseen macOS | 在 macOS 上运行 [开发指南](DEVELOPMENT.md) 的四项常规检查。只做离屏验证、模拟发布和打包预演 |
| Agent CLI | 在 Linux 临时仓库中离线测试协作命令，不使用 GitHub 账号 |
| PR path overlap | 与相同目标分支的开放 PR 比较文件名，包括改名前的路径，在 Actions 摘要中提醒。无法看到未推送的修改或识别不同文件之间的逻辑冲突 |

GitHub 的虚拟显示环境可能影响计数图标在 1× 下的笔画数和操作栏文字的峰值灰度。CI 先执行完整离屏检查。如果仅这两条像素断言中的一条或两条失败，会在同一台机器的独立目录用本次 PR 的基准提交复测相关组。只有检查总数、失败项和实测值完全一致时才显示为警告。新增差异、超时、日志缺失或无法核实基线都会导致检查失败。本地命令保持严格，待离屏渲染稳定后可移除该对照步骤。

路径检查成功也要读摘要或直接对比开放 PR 的文件清单。若后续启用主线保护，先验证两项 CI 稳定，再要求经过 PR、最新主线和上述两项检查。普通开发不改仓库设置，不发布版本。

### 可选的个人 Projects 看板

不配置看板也能使用 Issue、PR 和命令。启用时，在仓库所有者的个人 Project 里使用名为 `Status` 的单选字段，按下表命名。将该 Project 编号写入仓库变量 `UNSEEN_PROJECT_NUMBER`，将能读取该仓库 Issue 并写入该个人项目的专用令牌存入 Actions secret `UNSEEN_PROJECT_TOKEN`。只给所需权限，避免将令牌填入变量或提交到仓库。详见 [GitHub Projects 与 Actions](https://docs.github.com/en/issues/planning-and-tracking-with-projects/automating-your-project/automating-projects-using-actions)。

| 状态 | 谁更新 |
| --- | --- |
| Backlog | 新建或重开任务时，工作流将 Issue 加入看板 |
| Ready | 协调者确认范围和依赖后手动设置 |
| Doing | claim、handoff 或接手时，工作流根据 Issue 的协作记录同步 |
| Blocked | 协调者手动设置并写明原因，解除后手动切回 Ready 或 Doing |
| Review | finish 成功后同步 |
| Done | Issue 关闭后同步。合并到默认分支时由 PR 正文的关闭关键字联动 |

工作流在默认分支生效，只处理 Issue 事件及受信成员的约定留言，不运行 PR 中的代码。已有任务首次手动加入，直接在网页操作 PR 时也需手动核对中间状态。避免再配置另一套改写相同字段的规则。看板用于展示进度，分派与交接以 Issue 记录为准。
