# Claude2Codex

将本机 Claude Code 主会话分批导入 Codex 桌面版。macOS 14+，SwiftUI，无第三方依赖。预览版 0.1.0。

## 使用

1. 安装包含 Codex 服务的 ChatGPT.app 或 Codex.app 到 /Applications。当前优先使用 ChatGPT.app，目标为默认的 ~/.codex。
2. 双击 Claude2Codex.app。启动时只扫描 ~/.claude/projects/*/*.jsonl，按首条可用用户文本的工作目录分组，无日期限制。列表标题取正文开头。
3. 建议先停用正在写入的 Claude Code 会话。勾选一条非敏感对话试迁，确认后再批量操作。筛选不会清空之前的勾选。
4. 在 Codex 桌面版打开原项目目录，必要时重启并搜索旧对话。旧路径失效时可能无法直接继续。工具不改侧栏排序、项目收藏或工作区配置。
5. 「迁移记录」可打开备份目录或归档该批新建的会话。归档也会隐藏之后的消息，可在 Codex 中恢复。不会删除原始对话或回滚项目代码。

## 数据与限制

- 仅向桌面版自带的 app-server 提交 SESSIONS，使用实验性 externalAgentConfig/import，每批 10 条。无需 Claude 登录。应用本身不向外部服务器上传文件，Codex 服务及后续对话受其自身账户、联网与数据设置影响。
- 备份位于 ~/Library/Application Support/Claude2Codex/Batches，包含明文原件，可能含敏感信息。每次重试也会备份，需要预留空间。文件编号从 0 开始，对应 results.json 数组下标。移走批次目录将使应用无法再归档该批。
- verified 表示 thread/read 核对了 ID 和工作目录。skipped 表示服务未返回新会话，可能是重复项。failed、unknown、pending、unverified 请对照 Codex 导入历史检查。中断时可能已有部分导入尚未记录。archived 表示已归档。
- 转换和去重由桌面服务决定。扫描数量不代表导入成功数量。不保证完整保留附件、图片、工具输出、分支、时间戳或标题。跳过嵌套子代理、符号链接和缺少可读用户文本或绝对工作目录的文件。仅支持本机默认数据目录。
- 使用当前用户权限运行。只导入可信文件，勿编辑批次清单。桌面端协议变更可能影响兼容性。

## 开发

安装 Xcode 后执行 `./build.sh`。脚本先在 .build 下的隔离 HOME 和 CODEX_HOME 用合成数据测试跨项目扫描、分批迁移、备份、消息回读、去重和归档，再生成临时签名的 .build/Claude2Codex.app。未公证。测试不覆盖真实桌面侧栏和发送下一条消息。
