# Claude2Codex

在 Mac 上将本机 Claude Code 对话迁移到 Codex 桌面版。SwiftUI 应用，支持 macOS 14 及以上版本。预览版 0.4.0。

[English](README.en.md)

## 使用方法

1. 将带有 Codex 本地服务的 ChatGPT.app 或 Codex.app 安装到「应用程序」。无需登录 Claude，无需单独安装命令行工具。
2. 双击 Claude2Codex.app。它会扫描 `~/.claude/projects/*/*.jsonl`，不限制日期。界面默认跟随系统。左下角的语言菜单支持简体中文、繁體中文、English 和日本語。语言设置只影响本应用，保留会话原文。
3. 在侧栏按项目挑选，或选「普通对话」排除识别出的定时任务。点项目名称可以展开。勾选整组会包含筛选结果中的折叠项。「仅选最新」按原文件修改时间选择组内最新的一条，其他组保持不变。
4. 在「已选择」核对跨项目的选择。折叠和筛选都不会清空选择。搜索框只匹配预览标题。点列表上方的「大小」或「修改时间」可切换排序。
5. 点击「继续」查看所选文件总大小、可用空间、定时任务数和当前筛选隐藏的勾选项。文件大小仅代表原始记录，Codex 还需要额外存储空间。建议先结束正在写入的 Claude Code 会话，再用一条不敏感的记录试迁。
6. 点击「导入到 Codex」开始。每批最多 10 条。选择停止会完成当前批次，已导入的记录会保留。迁移期间请勿退出应用。
7. 在 Codex 桌面版打开原项目目录，必要时重启并搜索旧对话。旧路径失效时可能无法直接继续。工具不改侧栏排序、项目收藏或工作区配置。
8. 「迁移记录」可以查看批次统计、打开备份目录或归档新建的会话。归档会同时隐藏迁移后新增的消息，可在 Codex 中恢复。不会删除原始对话或回滚项目代码。

快捷键包括 ⌘R 重新扫描、⇧⌘H 查看历史、⌘Return 查看确认页。确认页上的「返回」可取消操作。

## 列表分组

- Claude 在 `Library/Application Support/Claude/scratch-workspaces/` 下创建的工作区统一显示为「临时对话」。其他目录里的同名项目和以 `scratch-` 开头的普通项目仍按各自路径区分。
- `<项目>/.claude/worktrees/<名称>` 中的对话归入所属项目，标注「工作树」。将指针停在标注上可查看原目录。
- 同一分组内按定时任务名称或相同的对话标题折叠。标题预览优先取可读用户文本的前 160 个字符，合并空白，跳过开头的系统提醒，提取粘贴内容或命令参数。找不到后续正文时保留系统提醒或命令占位。
- 分组只改变 Claude2Codex 中的展示和勾选范围。每条会话仍使用自己的原始路径和工作目录分别导入，Codex 桌面版的分组与标题由其导入服务决定。

## 数据与限制

- 仅向桌面版自带的 app-server 提交 SESSIONS，使用实验性 externalAgentConfig/import，每批 10 条。无需 Claude 登录。应用本身不向外部服务器上传文件，Codex 服务及后续对话受其自身账户、联网与数据设置影响。
- 备份位于 ~/Library/Application Support/Claude2Codex/Batches，包含明文原件，可能含敏感信息。每次重试也会备份，需要预留空间。文件编号从 0 开始，对应 results.json 数组下标。移走批次目录将使应用无法再归档该批。
- verified 表示 thread/read 核对了 ID 和工作目录。skipped 表示服务未返回新会话，可能是重复项。failed、unknown、pending、unverified 请对照 Codex 导入历史检查。中断时可能已有部分导入尚未记录。archived 表示已归档。
- 转换和去重由桌面服务决定。扫描数量不代表导入成功数量。不保证完整保留附件、图片、工具输出、分支、时间戳或标题。跳过嵌套子代理、符号链接和缺少可读用户文本或绝对工作目录的文件。仅支持本机默认数据目录。
- 使用当前用户权限运行。只导入可信文件，勿编辑批次清单。桌面端协议变更可能影响兼容性。

## 开发

安装 Xcode 26 或更新版本后执行 `./build.sh`。脚本先在 .build 下的隔离 HOME 和 CODEX_HOME 用合成数据测试临时工作区、工作树、标题提取、折叠与勾选、跨项目扫描、分批迁移、备份、消息回读、去重和归档，并检查语言资源，再生成临时签名的 .build/Claude2Codex.app。未公证。测试不覆盖真实桌面侧栏和发送下一条消息。


Claude2Codex 是独立工具。迁移流程参考 [Apple 迁移助理](https://support.apple.com/en-us/102613)，窗口采用原生 [侧栏](https://developer.apple.com/design/human-interface-guidelines/sidebars) 和 [工具栏](https://developer.apple.com/design/human-interface-guidelines/toolbars)。Claude 和 Codex 名称与标志用于标识数据来源及目标。
