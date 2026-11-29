# reminder

[English](README.md) | 简体中文

用 Swift 编写的 macOS 原生 Apple Reminders（提醒事项）命令行工具与本地 MCP Server，专为接入 AI Agent 设计。

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
```

需要 Apple silicon 与 macOS 26+。Homebrew 直接安装预编译包，不需要装 Xcode、Swift 工具链或 Command Line Tools。

## 能拿它干什么？

平时在 Mac 上写代码或聊天时顺口跟手边的 AI 说句话，整理好的结果直接同步到 iPhone 锁屏、Apple Watch、CarPlay 和家庭共享清单里：

- **看菜谱直接生成买菜清单**：*「周末想做寿喜烧和葱油拌面，家里还有鸡蛋和酱油，把缺的食材带份量加进『买菜』生鲜清单，顺便把买牛奶指派给家属。」* —— 直接写入 Reminders 原生生鲜购物清单（去超市看手机会自动按生鲜品类分拣），支持共享列表成员指派。
- **防忘续费扣款与周期性生活杂事**：*「刚开了个免费试用，12 月 12 号自动扣年费，帮我设个提前两天提醒并附上退订链接；再把换净水器滤芯（每半年）、猫驱虫（每月 15 号）设好循环提醒。」* —— 账单邮件或订单截图随手甩给 AI，省得自己点开 App 一层层翻日历和重复规则。
- **出门打包与上下车 / 位置提醒**：*「下周五去东京玩四天，从『短途出行』模板拉一份新清单，按『证件电子』『洗护衣物』『出门前断电喂猫』分好栏；再加一条明天上车时提醒我拿玄关的退货快递。」* —— 原生支持模板实例化、列表内分栏（Sections），以及连上车载蓝牙（`gettingInCar`）或到达指定地点触发。
- **清理攒了半年的 Siri 随手记坟场**：*「帮我扫一遍默认收件箱里那两百条陈年杂事：零散买东西的合并成子任务，按 `#跑腿`、`#账单`、`#想看` 打好标签，建个『周末顺手办』智能列表，明显过期的清掉并列给我看。」* —— 每次删除都会先在本地加锁记账，就算 AI 手滑删多了也能随时 `restore` 恢复。

## 为什么不用 AppleScript / 快捷指令 / EventKit？

- **支持现代版「提醒事项」的完整功能**：苹果自 2019 年重构 Reminders 后，一直没有把新特性开放给公开的 `EventKit` 和 `AppleScript`。基于公开接口的工具既读不到也改不了 `#标签`、子任务层级、列表内分栏（Sections）、列表分组文件夹（Groups）、智能列表（Smart Lists）、模板（Templates）、提前提醒（Early Alerts）、紧急标记（Urgent）、生鲜购物清单和上下车/地理围栏触发。`reminder` 直接调用系统原生 `ReminderKit` 框架，同时不绕过 `remindd` 去裸查底层私有 SQLite 表。
- **专门针对大模型干活加了防呆护栏**：
  - **后台零弹窗卡死**：只有你手动执行 `reminder setup` 时才会请求系统提醒事项授权；日常 CLI 和 MCP 调用全部跑在剥离了宿主权限的一次性隔离子进程里（`responsibility_spawnattrs_setdisclaim`），缺权限直接秒退 `exit 3`，绝不会弹出系统权限框把后台 Agent 挂死。
  - **删前记账，随时反悔（`deleted` / `restore`）**：每次删除都会先加文件锁记录到 `~/Library/Application Support/RemindersCLI/deleted.json` 再执行。AI 删错东西随时可以用 `reminder restore` 原位捞回；工具故意不提供永久清空命令，也绝不触碰系统全局的「最近删除」。
  - **防静默覆盖与防盲目重试**：修改操作要求携带乐观锁 `version`；如果子进程在进入写入阶段后超时或异常退出，会明确返回 `outcomeUnknown`（`exit 5`），提醒 Agent 先查当前状态而不是无脑重发建出一堆重复项。遇到包含未知系统过滤规则的智能列表会自动保持只读，绝不写坏原有配置。

## 接入你的 AI（两种方式）

### 方式一：给终端 / 编码类 Agent 用（Claude Code、Codex、Cursor、Pi 等）—— 零 MCP 上下文损耗

不需要挂常驻 MCP 把 35 个工具的 Schema 每轮对话都塞进上下文烧 Token。装好后直接在你的 `CLAUDE.md`、`AGENTS.md` 或 Skill 里加三行说明，Agent 用到哪个命令会自己按需查 Schema：

```markdown
使用 `/opt/homebrew/bin/reminder`（加 `--json`）读取、创建和整理 Apple Reminders。
先跑 `reminder --help` 查看命令列表；调用不熟悉的命令前跑 `reminder <cmd> --help --json` 查看精确的 `inputSchema`。
如果写操作返回退出码 `5`（`outcomeUnknown`），必须先检查当前状态，禁止盲目重试。
```

### 方式二：给桌面聊天客户端用（Claude Desktop 等）—— 本地 MCP Server

同一个二进制内置了基于官方 `modelcontextprotocol/swift-sdk` 的 `stdio` MCP Server，暴露完全相同的 35 个强类型工具：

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

首次使用前请先在终端跑一次 `reminder setup` 完成系统授权（`reminder mcp` 启动时绝不主动弹窗）。

## 支持的能力范围

CLI 与 MCP 底层共用同一套 Schema 与校验逻辑，共 35 个操作：

- **单条提醒与字段**：原生多条件检索与分页（按文本、列表、完成状态、`#标签`、智能列表查询）；新建、稀疏修改、完成/取消完成、软删除与恢复；支持备注、URL、优先级、旗标、紧急标记、不因时区漂移的自然日/本地时间、提前提醒、循环规则、父子任务、分栏归属与排序、位置/上下车触发、联系人消息触发、共享列表成员指派、图片附件。
- **列表与组织结构**：列表管理（新建、改名、颜色与图标、置顶、生鲜购物清单模式、排序方式、顺序调整、清理已完成项、删除）、文件夹分组（Groups）、列表内分栏（Sections，单次保存完成改名与移位）、全局标签（统计、改名/合并、移除）。
- **智能列表与模板**：读取智能列表匹配项、按过滤规则原生创建和稀疏修改智能列表、将列表保存为模板、从模板生成新列表。
- **状态自检**：`reminder doctor --json` 在不弹窗的前提下检查签名、权限状态与存储读取探针。

## 为什么 CLI 参数是严格 JSON？（给 Agent 用的传输协议）

`reminder` 的命令行不是给人类手敲 `--due "下周五"` 这种模糊语法糖设计的，而是专门给 Agent 零歧义调用的结构化接口：CLI 和 MCP 共用完全一致的强类型 JSON 结构（日期保留日历字面分量不乱转 UTC，修改明确区分 `set` 与 `clear`），Agent 在本地敲 `--help --json` 就能直接拿到该命令的精确 JSON Schema：

```sh
reminder --version --json
reminder --help
reminder add --help --json
reminder sections edit --help --json
reminder doctor --json
```

退出码固定且可预期：`0` 成功，`1` 参数错误（`invalidInput`），`2` 未找到 / 重名歧义 / 版本冲突，`3` 权限或沙盒拒绝，`4` 当前系统不支持（`unsupported`），`5` 结果未决（`outcomeUnknown`），`6` 底层或 IO 错误。完整字段结构与工具清单见 [docs/facade-api.md](docs/facade-api.md)。

## 已知限制与说明

- **macOS 26+ 与私有框架依赖**：仅支持 Apple silicon 上的 macOS 26 及以上版本。由于依赖系统私有 `ReminderKit`，若跨系统版本遇到未开放的能力会明确返回 `unsupported`，不会伪造空成功。
- **Ad-hoc 签名**：Homebrew 预编译包使用 ad-hoc 签名（未做 Apple Developer ID 公证），大版本升级后可能需要重新执行一次 `reminder setup`。通过 `brew install` 安装不会附带浏览器隔离标记；如果用浏览器手动下载 `.tar.gz`，首次运行可能需要在「系统设置 > 隐私与安全性」里放行。
- **导出附件原图字节（`reminder image`）**：日常读写提醒、添加或移除图片附件只需要「提醒事项」权限。只有调用 `reminder image` 读取原图文件字节时，才需要给 `/opt/homebrew/opt/reminder/libexec/Reminder.app` 开启「完全磁盘访问权限」（Full Disk Access，未开启时报错会直接附带设置跳转命令）。
- **本地保存与 iCloud 同步**：命令返回成功代表本机提醒事项服务已保存，不代表另一台 iCloud 设备已完成远端同步。

## 详细文档

- [安装方式、源码编译与 MCP 配置](docs/install.md)
- [共享 Facade、JSON Schema 与 MCP 接口规范](docs/facade-api.md)
- [支持特性清单与安全拒绝边界](docs/coverage.md)
- [整体架构与子进程权限隔离](ARCHITECTURE.md)

## 致谢与开源协议

架构与私有 API 调研参考了 [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) 与 [viticci/remctl](https://github.com/viticci/remctl)（仅作只读调研取证，未复制或内置其代码）。MCP 服务端基于官方 [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk) 构建。

本项目采用 [MIT License](LICENSE) 开源；第三方依赖各自保留其原有协议。
