<img src="docs/AppIcon.png" width="100" height="100" align="right" alt="Claude2Codex">

# Claude2Codex

[English](README.md) · **简体中文**

将本机 Claude Code 的对话复制到 **Codex 桌面版**。导入前可以预览每条对话会放到哪个项目，已有项目会按目录匹配，原文件留在本机。

**[下载 Claude2Codex.dmg](https://github.com/shaw-baobao/Claude2Codex/releases/latest/download/Claude2Codex.dmg)** · [版本说明与 SHA-256 校验文件](https://github.com/shaw-baobao/Claude2Codex/releases/latest)

macOS 14 及以上 · 支持 Apple 芯片和 Intel · 无需打开终端

## 为什么做这个工具

Claude 动不动就封号，这回轮到了我。好在 Claude Code 的对话记录还在我的 Mac 上。我想把它们搬到 Codex 里接着聊，就写了 Claude2Codex。

## 安装

1. 确认「应用程序」里已有自带 Codex 服务的 ChatGPT.app 或 Codex.app。只要本机还保留 Claude Code 的对话文件，就可以在不登录 Claude 的情况下迁移，无需另装命令行工具。
2. 如果旧版 Claude2Codex 正在运行，请先退出。打开 **Claude2Codex.dmg**，双击 **Claude2Codex** 即可自动安装并启动。也可以把图标拖到「应用程序」后再打开。
3. 安装版启动后，推出磁盘映像。以后直接从「应用程序」打开即可。

> [!NOTE]
> 预览版采用临时签名，尚未通过 Apple 公证，macOS 可能会阻止首次打开。系统允许启动后，自动安装才会开始。

应用默认安装到 `/Applications`，该目录不可写时使用 `~/Applications`。应用会校验安装副本，更新旧版前会请求确认。再次打开相同的下载副本会转到安装版。遇到同名的其他文件时，应用会保留原件，允许从当前位置运行。

## 迁移

1. 应用会扫描 `~/.claude/projects/*/*.jsonl`，不限制日期。左下角可以切换简体中文、繁體中文、English 和日本語，保留会话原文。
2. 按项目选择，或选「普通对话」排除识别出的定时任务。相同的定时任务或标题会折叠。勾选整组包含筛选结果中的折叠项。搜索只匹配预览标题。
3. 点「大小」或「最后对话时间」排序。项目、分组和「仅选最新」都按对话中最后一条带有效时间的用户或 Claude 文字消息判断，忽略工具输出、接口报错和文件修改时间。缺少有效时间的对话显示「—」，按时间排序时排在最后。
4. 在「已选择」核对跨项目的选择。点「继续」预览 Codex 目标项目、失效目录、文件总大小、定时任务和隐藏选择。点左下角的 ⓘ 查看备份和可用空间。预览不会创建项目或导入对话。
5. 建议先结束正在写入的 Claude Code 会话，用一条不敏感的记录试迁。点「导入」开始。每批最多 10 条。选择停止会完成当前批次，已导入的记录会保留。迁移期间请勿退出应用。
6. 在 Codex 中打开对应项目或搜索对话。侧栏未刷新时可重新打开桌面版。「迁移记录」可查看批次统计、打开备份、重试归组或归档新建的会话。归档也会隐藏后续新增消息，可在 Codex 中恢复。归档不会删除项目或源文件。

⌘R 重新扫描，⇧⌘H 打开迁移记录，⌘Return 查看确认页。点「取消」会保留当前选择。

### 已核对的项目没有出现在侧栏

在支持的桌面版本上，新迁移的对话会自动补全侧栏关联。对早先迁移的批次，打开「迁移记录」，点「补全侧栏」，核对项目名和条数后确认。如果窗口仍显示旧列表，请等手头的任务完成，完全退出并重新打开 Codex。无需重新导入。

应用会先向本机服务核对项目和对话，只补全 `~/.codex/.codex-global-state.sqlite` 中缺失的关联，保留原有分组、置顶和项目顺序。不会使用旧版 JSON 文件。修改前会将涉及的设置以明文备份到批次目录下的 `Sidebar-….json`，请勿分享。格式不兼容或写入冲突时，侧栏保持原样。

## 对话时间

Codex 按更新时间排序时，最近的对话排在前面。Claude2Codex 用第一条和最后一条带时间的有效文字消息，分别恢复创建时间和更新时间。置顶和排序偏好保持不变。

早先导入的对话可在「迁移记录」中点「恢复原时间」。如果 Codex 打开对话时保存了新设置，导致旧对话排到前面，也可以用这个功能。已续聊或无法核对的对话会跳过。批次日期始终显示实际迁移时间。

## 项目归属

没有匹配项目时，点确认页的「新建项目…」可以改项目名，点「完成」更新预览。也可以直接点「导入」使用默认名称。首条对话导入成功后才会创建项目。

- 按完整目录匹配 Codex 本地项目的主目录和附加目录。匹配到一个项目会复用它。多个项目共用目录时，需在确认页选择。同名但路径不同的项目会分开，必要时在新名称后添加父目录。
- `<项目>/.claude/worktrees/<名称>` 下的对话归入主项目，默认保留工作树目录。Claude 临时工作区的对话保持独立。每条对话分别导入，列表折叠不会合并内容。
- 原工作目录不存在时，Codex 可能跳过对话。点「目录失效」可让已移除的工作树使用主目录，给已搬迁的项目选择新位置，或为失效的临时对话分别建立空目录。临时目录位于 `~/Library/Application Support/Claude2Codex/Temporary Workspaces`。只选择可信目录，继续会话时 Codex 会使用该位置。
- 替代目录只用于缺失路径的导入副本。应用在隔离的临时来源中改写对应的顶层 `cwd`，保留原件和原始备份。临时副本在操作结束后清理。应用会读取 Codex 导入历史，按原始文件路径关联副本和原件以避免重复。此功能不恢复代码、仓库或分支。

## 数据与限制

- 应用使用桌面版自带的 app-server。通过实验性 `externalAgentConfig/import` 仅导入 SESSIONS，通过 `project/list`、`project/create` 和 `thread/metadata/update` 维护项目归属。仅支持默认数据目录。应用本身不向外部服务器上传文件，Codex 服务及后续对话受其自身账户、联网与数据设置影响。
- 仅对已核对的导入记录恢复时间。应用会先备份原值，再校正会话文件头中的创建时间和文件修改时间。如果索引时间不符，还会通过事务更新 Codex 本地数据库（`state_5.sqlite`）中该条记录的创建和更新时间。格式不兼容或数据库繁忙时可能跳过，可查看报告中的 `datesRestored`，或在「迁移记录」中重试。
- 明文备份位于 `~/Library/Application Support/Claude2Codex/Batches`，可能含敏感信息。导入和替代目录副本需要额外空间。备份从 0 开始编号，对应 `results.json` 数组下标。请勿编辑清单。移走批次目录会影响重试和归档。
- 0.5 版起，`verified` 表示已向本机服务核对会话 ID、工作目录和项目归属。侧栏是否显示还需在桌面版查看。`skipped` 表示已导入过或服务未返回新会话。`missingFolder` 表示原目录不可用。`projectPending` 可从「迁移记录」重试归组，无需再次导入。不会自动移动用户另行分配的对话。
- `failed`、`unknown`、`pending`、`unverified` 请对照 Codex 导入历史检查。中断时可能已有部分导入尚未记录。`archived` 表示已归档。旧版报告可继续查看。
- 扫描数量不代表导入成功数量。附件、图片、工具输出、分支、时间戳和标题可能变化。跳过嵌套子代理、符号链接和缺少可读用户文本或绝对工作目录的文件。桌面端协议变更可能影响兼容性。

## 开发

本机构建需要 Xcode 26 或更新版本，以及上文所述的桌面应用。打包还需要 Python 3.11 或更新版本。

- `./build.sh` 运行测试并在 `.build/` 生成开发版，开发版不会自动安装。
- `./build.sh --release` 构建支持自动安装的通用版，挂载并检查磁盘映像，生成 `.build/Claude2Codex.dmg` 和对应的 `.sha256` 校验文件。
- 在 [GitHub Actions](https://github.com/shaw-baobao/Claude2Codex/actions/workflows/package.yml) 点击 **Run workflow** 即可生成可下载的测试版 DMG。发布时，递增 `Info.plist` 中的版本号和构建号，再推送与版本号一致的标签，例如 `v0.5.2`。工作流会核对版本，并把 DMG 和校验文件发布到 GitHub Releases。

构建会检查四种语言，在隔离目录中用模拟对话测试迁移，并在临时目录验证安装与升级。GitHub 构建机仅在测试时使用指定版本的 Codex 服务，安装包不包含该服务。测试不会发送模型消息，也不验证真实桌面侧栏。

## 许可证

Claude2Codex 采用 [MIT 许可证](LICENSE)。

Claude2Codex 是独立工具。界面参考 [Apple 迁移助理](https://support.apple.com/en-us/102613)、[侧栏](https://developer.apple.com/design/human-interface-guidelines/sidebars) 和[工具栏](https://developer.apple.com/design/human-interface-guidelines/toolbars)。Claude 和 Codex 名称与标志用于标识数据来源及目标。
