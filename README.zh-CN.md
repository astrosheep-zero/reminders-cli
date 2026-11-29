# reminder

[English](README.md) | 简体中文

纯 Swift 编写的 macOS 原生 Apple Reminders（提醒事项）应用，支持作为 CLI 直接使用，或作为本地 MCP Server 运行。

支持提醒事项的全套功能，包括定时、重复、地点触发、共享列表、标签、分栏（Sections）和智能列表等。由于 Apple 目前公开的 `EventKit` 做不到其中不少功能，本项目直接使用了系统底层的 `ReminderKit` 框架。

接进 Claude、Codex、Cursor 等工具后，平时在 Mac 上顺手就能打理同步到 iPhone、Apple Watch 和 CarPlay 的日常事项：

- 发张菜谱或报几个菜名，把缺的食材写进「生鲜购物清单」，到超市掏出 iPhone 自动按品类分区，也能直接指派给共享列表里的家人
- 丢一张订阅截图或账单邮件，设好扣费前两天提醒并附上退订链接，或者配好换滤芯、猫驱虫这类周期提醒
- 出门前按模板拉一份打包清单并分好栏，或者加一条明天连上车载蓝牙（上车）时带退货快递的提醒
- 把平时对着手机/手表喊 Siri 攒下来的一堆杂乱待办归类打标、合并子任务、清掉过期项

## 安装

需要 Apple silicon 与 macOS 26+：

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
```

首次使用前运行一次 `reminder setup` 完成「提醒事项」系统授权。

## 接入方式

### 命令行（Claude Code / Codex / Cursor 等）

能直接跑命令的 Agent 可以通过 `--help --json` 按需查看单个命令的参数结构，省去常驻加载 35 个 MCP 工具 Schema 的上下文开销。在 `CLAUDE.md` 或 `AGENTS.md` 里加上：

```markdown
使用 `/opt/homebrew/bin/reminder`（带 `--json`）读写和整理 Apple Reminders。
先跑 `reminder --help` 看命令列表；用具体命令前跑 `reminder <cmd> --help --json` 查看它的 `inputSchema`。
如果写操作退出码为 `5`（`outcomeUnknown`），先查当前状态再决定是否重试。
```

### MCP Server（Claude Desktop 等）

同一个二进制加 `mcp` 参数即可作为 `stdio` MCP Server 运行，提供同样的 35 个工具：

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

为了让大模型改写个人待办时更稳妥，运行时做了几层保护：

1. 权限隔离：只有 `reminder setup` 会请求系统授权；日常命令和 MCP 调用都在独立的子进程（`responsibility_spawnattrs_setdisclaim`）中执行，缺权限时直接返回退出码 `3`，避免后台任务被系统弹窗挂起。
2. 删除可恢复：删除提醒前会先记录到本地 `~/Library/Application Support/RemindersCLI/deleted.json`，误删时可用 `reminder restore` 恢复。
3. 并发与重试保护：修改操作通过 `version` 校验防止覆盖；若写入中途超时或异常退出，返回 `outcomeUnknown`（退出码 `5`），提示 Agent 先核对状态再决定是否重试。

CLI 与 MCP 共用同一套严格 JSON Schema（如 `--fields-json`、`--set-json`），由模型负责自然语言解析，工具层只做确定性读写：

```sh
reminder --version --json
reminder --help
reminder add --help --json
reminder doctor --json
```

## 限制

- 依赖系统私有 `ReminderKit` 框架，仅支持 Apple silicon 与 macOS 26+，系统版本更新可能影响部分接口。
- 预编译包使用 ad-hoc 签名（未公证），升级版本后可能需要重新运行一次 `reminder setup`。
- 导出附件原图（`reminder image`）需要给 `/opt/homebrew/opt/reminder/libexec/Reminder.app` 开启「完全磁盘访问权限」；其余读写和增删图片只需「提醒事项」权限。

## 文档

- [安装与源码编译](docs/install.md)
- [CLI / MCP 接口与 JSON Schema](docs/facade-api.md)
- [功能范围与边界说明](docs/coverage.md)
- [架构设计](ARCHITECTURE.md)

## 致谢与协议

私有 API 与架构调研参考了 [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) 和 [viticci/remctl](https://github.com/viticci/remctl)。MCP 基于官方 [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk)。

[MIT License](LICENSE)
