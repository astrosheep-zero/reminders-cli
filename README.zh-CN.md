# reminder

[English](README.md) | 简体中文

macOS 上的 Apple Reminders（提醒事项）命令行工具与本地 MCP Server，用 Swift 编写。

苹果在 iOS 13 / macOS 10.15 重写提醒事项之后，一直没有把新功能放进公开的 `EventKit` 和 `AppleScript`。市面上基于公开接口的工具只能读写最基础的标题和时间，碰不了 `#标签`、子任务、分栏（Sections）、列表分组、智能列表、模板、生鲜购物清单（Groceries）或上下车触发。

`reminder` 直接调用系统底层的 `ReminderKit` 框架（不直接读改私有 SQLite 文件），把这套完整能力同时暴露成 CLI 和 MCP，方便接进 Claude、Codex、Cursor 等工具里打理日常琐事，同步到 iPhone、Apple Watch 和 CarPlay：

- 发张菜谱或报几个菜名，把缺的食材写进「生鲜购物清单」，到超市掏出 iPhone 自动按品类分区，也能直接指派给共享列表里的家人
- 丢一张订阅截图或账单邮件，设好扣费前两天提醒并附上退订链接，或者配好换滤芯、猫驱虫这类周期提醒
- 出门前按模板拉一份打包清单并分好栏，或者加一条明天连上车载蓝牙（上车）时带退货快递的提醒
- 把平时对着手机/手表喊 Siri 攒下来的一堆杂乱待办归类打标、合并子任务、清掉过期项

## 安装

需要 Apple silicon 和 macOS 26 及以上系统。Homebrew 直接安装预编译包，不需要装 Xcode 或 Swift 工具链：

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
```

安装过程不会自动运行程序或弹权限窗；首次使用前手动跑一次 `reminder setup` 授权访问提醒事项即可。

## 接入方式

### 命令行（Claude Code / Codex / Cursor 等）

如果 Agent 本身能跑命令，不需要挂 MCP（省得每轮对话都把 35 个工具的 Schema 塞进上下文）。在 `CLAUDE.md`、`AGENTS.md` 或对应配置里加几句说明，Agent 用到时自己查 `--help --json` 即可：

```markdown
使用 `/opt/homebrew/bin/reminder`（带 `--json`）读写和整理 Apple Reminders。
先跑 `reminder --help` 看命令列表；用具体命令前跑 `reminder <cmd> --help --json` 查看它的 `inputSchema`。
如果写操作退出码为 `5`（`outcomeUnknown`），先查当前状态，不要直接重试。
```

### MCP Server（Claude Desktop 等）

同一个二进制加 `mcp` 参数即可作为 `stdio` MCP Server 运行（基于官方 `modelcontextprotocol/swift-sdk`），提供同样的 35 个工具：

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

把真实的个人待办交给大模型改写有几个常见坑，这里在运行时层面做了限制：

1. 不在后台弹窗卡死进程。只有 `reminder setup` 会触发系统授权弹窗；普通命令和 `reminder mcp` 跑在剥离了调用方权限的独立子进程（`responsibility_spawnattrs_setdisclaim`）里，缺权限直接返回退出码 `3`。
2. 删前记账，可恢复。删除前会先加文件锁写入本地 `~/Library/Application Support/RemindersCLI/deleted.json`，误删可随时用 `reminder restore` 恢复。不提供永久清空命令，也不碰系统自带的「最近删除」。
3. 版本校验与不确定状态。修改提醒事项需要传入当前 `version` 防覆盖；如果写入中途超时或崩溃，返回 `outcomeUnknown`（退出码 `5`），避免客户端盲目重试建出重复项。包含未知系统过滤条件的高级智能列表只读，拒绝修改以防写坏配置。

另外，CLI 参数统一使用严格 JSON（例如 `--fields-json`、`--set-json`），没有做 `--due tomorrow` 这类自然语言缩写。自然语言解析本来就是模型干的事，CLI 只负责和 MCP 共用同一套无歧义 Schema：

```sh
reminder --version --json
reminder --help
reminder add --help --json
reminder doctor --json
```

## 支持范围与限制

支持全部 35 个读写操作：提醒事项查询与分页、子任务、备注/URL、优先级/旗标/紧急、自然日与本地时间、提前提醒、循环规则、地理围栏与上下车触发、联系人触发、共享指派、图片附件；以及列表、列表分组、分栏（Sections）、标签、智能列表、列表模板的增删改查。详见 [docs/coverage.md](docs/coverage.md) 与 [docs/facade-api.md](docs/facade-api.md)。

需要注意的限制：

- 依赖私有 `ReminderKit`，仅支持 Apple silicon + macOS 26+。不同系统版本或账号不支持的字段会明确报错 `unsupported`，不会静默忽略。
- 预编译包使用 ad-hoc 签名（未公证），升级版本后可能需要重新跑一次 `reminder setup`；若用浏览器直接下载 `.tar.gz` 需在「系统设置 > 隐私与安全性」放行（走 `brew install` 无此问题）。
- 普通读写和增删图片附件只需「提醒事项」权限；只有用 `reminder image` 导出原图字节时，才需要给 `/opt/homebrew/opt/reminder/libexec/Reminder.app` 开完全磁盘访问权限（报错信息里附有跳转命令）。
- 命令返回成功只代表本机已保存，不代表 iCloud 已同步到其他设备。

## 文档

- [安装与源码编译](docs/install.md)
- [CLI / MCP 接口与 JSON Schema](docs/facade-api.md)
- [功能范围与边界说明](docs/coverage.md)
- [架构设计](ARCHITECTURE.md)

## 致谢与协议

前期私有 API 与架构调研参考了 [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) 和 [viticci/remctl](https://github.com/viticci/remctl)（仅作只读参考，未复制代码）。MCP 基于 [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk)。

[MIT License](LICENSE)
