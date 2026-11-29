# reminder

[English](README.md) | 简体中文

纯 Swift 编写的 macOS 原生 Apple Reminders 应用，支持作为 CLI 直接使用，或作为本地 MCP Server 运行。

支持定时、重复、地点触发、共享列表、标签、分栏（Sections）和智能列表等全套功能。由于 Apple 公开的 `EventKit` 做不到其中不少能力，本项目直接基于系统底层的 `ReminderKit` 框架实现。

接入你的 Agent Harness（或者直接让 AI 跑一下 `reminder --help`），平时随口就能用：

- 「今晚做寿喜烧和葱油拌面，把要去超市买的菜加到 Reminders」
- 「下周去东京玩四天，帮我把要带的东西加进 Reminders」
- 「记一下这个免费试用，扣费前两天提醒我退订」
- 周末和 AI 头脑风暴完，总结出行动项并顺手把平时杂乱的 Inbox 理干净

## 安装

环境要求：Apple silicon，macOS 26+。

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
```

首次运行 `reminder setup` 会请求系统「提醒事项」授权。

## 接入方式

### CLI（Claude Code / Codex / Cursor 等）

Agent 可通过 `reminder <cmd> --help --json` 按需读取单个命令的 `inputSchema`，省去常驻加载 35 个 MCP 工具的上下文开销。可放进 `CLAUDE.md` 或 `AGENTS.md`：

```markdown
使用 `/opt/homebrew/bin/reminder`（加 `--json`）管理 Apple Reminders。
先跑 `reminder --help` 查看命令列表；调用前用 `reminder <cmd> --help --json` 查看参数 `inputSchema`。
退出码为 `5`（`outcomeUnknown`）时先查当前状态，不要盲目重试。
```

### MCP Server（Claude Desktop 等）

```json
{
  "mcpServers": {
    "reminders": {
      "command": "/opt/homebrew/bin/reminder",
      "args": ["mcp"]
    }
  }
}
```

## 设计细节

- 权限隔离：仅 `reminder setup` 会请求授权；日常调用均在隔离子进程（`responsibility_spawnattrs_setdisclaim`）中执行，未授权直接退出（`exit 3`），避免后台卡在系统弹窗。
- 误删恢复：删除前先写入本地 `~/Library/Application Support/RemindersCLI/deleted.json`，可用 `reminder restore` 恢复。
- 并发保护：修改需校验 `version`；写入中途超时或异常退出时返回 `outcomeUnknown`（`exit 5`），避免重复写入。
- 结构化参数：CLI 与 MCP 共用同一套严格 JSON Schema（`--fields-json`、`--set-json`），自然语言交由模型解析。

## 限制

- 依赖私有 `ReminderKit` 框架（Apple silicon，macOS 26+），系统升级可能影响部分接口。
- 预编译包为 ad-hoc 签名，版本升级后可能需要重跑一次 `reminder setup`。
- 仅导出原图字节（`reminder image`）需给 `/opt/homebrew/opt/reminder/libexec/Reminder.app` 开启完全磁盘访问权限；其余操作只需提醒事项权限。

## 文档

- [安装与源码编译](docs/install.md)
- [CLI / MCP 接口与 JSON Schema](docs/facade-api.md)
- [功能范围与边界说明](docs/coverage.md)
- [架构设计](ARCHITECTURE.md)

## 致谢与协议

私有 API 与架构调研参考了 [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) 和 [viticci/remctl](https://github.com/viticci/remctl)。MCP 基于 [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk)。

[MIT License](LICENSE)
