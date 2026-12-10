# reminder

[English](README.md) | 简体中文

用于管理 Apple 提醒事项的 macOS 原生命令行工具，无第三方依赖。

支持定时、重复、地点触发、共享列表、标签、分栏和智能列表。公开的 `EventKit` 没有提供其中不少能力，因此本工具直接使用系统的 `ReminderKit` 框架。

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

任何命令首次使用都会请求系统「提醒事项」授权（最多等 25 秒），`reminder setup` 等得更久。跑一下 `reminder lists` 能看到自己的列表即配置完成。

## 用法

在 `CLAUDE.md` 或 `AGENTS.md` 里加一句即可，Agent 会按需查看子命令用法：

```markdown
使用 `/opt/homebrew/bin/reminder` 管理 Apple Reminders，调用前先运行 `reminder --help` 查看用法。
```

也可以直接在终端使用：

```sh
reminder add '带充电器' '带护照' --list 旅行 --due 2030-05-09
reminder find --list 旅行 --due 2030-05-09 --no-completed
reminder edit '带充电器' --notes '再带一根备用线'
```

## 说明

- 日常命令只需「提醒事项」权限，不需要 root 或「完全磁盘访问权限」。用 `reminder image` 读取附件原图时，需额外给 `RemindersBridge.app` 开启「完全磁盘访问权限」。
- 预编译包使用 ad-hoc 签名（未公证），`brew upgrade` 升级版本后如提示无权限，重新运行一次 `reminder setup` 即可。
- 需要 Apple silicon 与 macOS 26+（基于系统私有 `ReminderKit` 框架，系统大版本更新可能影响兼容性）。

## 文档

- [安装与源码编译](docs/install.md)
- [CLI 命令、参数与 JSON 输出](docs/cli.md)
- [功能范围与边界说明](docs/coverage.md)
- [架构设计](ARCHITECTURE.md)

## 致谢与协议

感谢 [viticci/remctl](https://github.com/viticci/remctl) 以及[原生 API 笔记](docs/native-api.md)中列出的 ReminderKit 研究参考。

[MIT License](LICENSE)
