# reminder

English | [简体中文](README.zh-CN.md)

A pure Swift native macOS app for Apple Reminders. Works both as a CLI and as a local MCP server.

Supports the full Reminders feature set, including scheduled times, recurrence, location triggers, shared lists, tags, sections, and smart lists. Much of this isn't exposed by Apple's public `EventKit`, so `reminder` is built directly on macOS's native `ReminderKit` framework.

Hook it into your agent harness (or just tell your AI to run `reminder --help`) for everyday stuff:

- "I'm making shakshuka and stir-fry tonight, add what I need from the store to Reminders"
- "I'm going to Tokyo for four days next week, put a packing list in Reminders"
- "Remind me two days before this free trial renews so I can cancel it"
- After a weekend brainstorm with AI, turn the takeaways into action items and clean up your messy Reminders inbox

## Install

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
reminder lists
```

`reminder setup` requests macOS Reminders access on first use; run `reminder lists` to verify it can read your lists.

## Usage

### CLI (Claude Code, Codex, Cursor, etc.)

Add a line to `CLAUDE.md` or `AGENTS.md` and let the agent inspect subcommands on demand:

```markdown
Use `/opt/homebrew/bin/reminder` to manage Apple Reminders; run `reminder --help` first to see available commands and usage.
```

### MCP Server (Claude Desktop, etc.)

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

## Notes

- Only requires macOS Reminders access — no Full Disk Access or root needed (Full Disk Access on `Reminder.app` is only needed if exporting raw attachment files via `reminder image`).
- Prebuilt Homebrew binaries use ad-hoc signing (not notarized); if an upgrade resets permission, run `reminder setup` again.
- Requires Apple silicon and macOS 26+ (built on macOS's private `ReminderKit` framework, which may change across OS updates).

## Docs

- [Installation and source builds](docs/install.md)
- [CLI / MCP interface and JSON schemas](docs/facade-api.md)
- [Supported capabilities and refusals](docs/coverage.md)
- [Architecture](ARCHITECTURE.md)

## Acknowledgments & License

Private-API and architectural research referenced [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) and [viticci/remctl](https://github.com/viticci/remctl). MCP uses [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk).

[MIT License](LICENSE)
