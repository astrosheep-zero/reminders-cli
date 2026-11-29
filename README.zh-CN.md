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

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
reminder lists
```

首次运行 `reminder setup` 会请求系统「提醒事项」授权，跑一下 `reminder lists` 能看到自己的列表即配置完成。

## 接入方式

### CLI（Claude Code / Codex / Cursor 等）

在 `CLAUDE.md` 或 `AGENTS.md` 里加一句即可，Agent 会按需查看子命令用法：

```markdown
使用 `/opt/homebrew/bin/reminder` 管理 Apple Reminders，调用前先运行 `reminder --help` 查看用法。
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

## 说明

- 只需要系统的「提醒事项」（Reminders）访问权限，不需要 Full Disk Access 或 root（仅 `reminder image` 导出附件原图文件时需额外授权）。
- 预编译包使用 ad-hoc 签名（未公证），`brew upgrade` 升级版本后如提示无权限，重新运行一次 `reminder setup` 即可。
- 需要 Apple silicon 与 macOS 26+（基于系统私有 `ReminderKit` 框架，系统大版本更新可能影响兼容性）。

## 文档

- [安装与源码编译](docs/install.md)
- [CLI / MCP 接口与 JSON Schema](docs/facade-api.md)
- [功能范围与边界说明](docs/coverage.md)
- [架构设计](ARCHITECTURE.md)

## 致谢与协议

私有 API 与架构调研参考了 [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) 和 [viticci/remctl](https://github.com/viticci/remctl)。MCP 基于 [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk)。

[MIT License](LICENSE)
