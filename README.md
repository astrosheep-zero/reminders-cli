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

Requires Apple silicon and macOS 26+:

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
```

`reminder setup` requests macOS Reminders permission on first use.

## Usage

### CLI (Claude Code, Codex, Cursor, etc.)

Agents can inspect individual command schemas on demand via `reminder <cmd> --help --json` instead of loading all 35 MCP tool schemas into context every turn. Add to `CLAUDE.md` or `AGENTS.md`:

```markdown
Use `/opt/homebrew/bin/reminder` with `--json` to manage Apple Reminders.
Run `reminder --help` to list commands, and `reminder <cmd> --help --json` to inspect `inputSchema` before calling a command.
If a write exits `5` (`outcomeUnknown`), check current state before retrying.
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

## Design Notes

- Isolated permissions: Only `reminder setup` prompts macOS TCC. Normal calls run in one-shot isolated workers (`responsibility_spawnattrs_setdisclaim`) and exit `3` immediately if unauthorized, avoiding background dialog hangs.
- Reversible deletes: Deleted reminders are logged first to `~/Library/Application Support/RemindersCLI/deleted.json` and can be restored via `reminder restore`.
- Concurrency safety: Edits check a `version` token; mid-write timeouts or crashes exit `5` (`outcomeUnknown`) to prevent blind duplicate retries.
- Typed JSON wire format: CLI and MCP share one strict JSON schema (`--fields-json`, `--set-json`), leaving natural-language parsing to the model.

## Limitations

- Uses private `ReminderKit` APIs (Apple silicon, macOS 26+); macOS updates may affect compatibility.
- Prebuilt Homebrew binaries use ad-hoc signing, so upgrading may require running `reminder setup` again.
- Exporting raw attachment bytes (`reminder image`) requires Full Disk Access on `/opt/homebrew/opt/reminder/libexec/Reminder.app`; all other operations only need Reminders access.

## Docs

- [Installation and source builds](docs/install.md)
- [CLI / MCP interface and JSON schemas](docs/facade-api.md)
- [Supported capabilities and refusals](docs/coverage.md)
- [Architecture](ARCHITECTURE.md)

## Acknowledgments & License

Private-API and architectural research referenced [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) and [viticci/remctl](https://github.com/viticci/remctl). MCP uses [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk).

[MIT License](LICENSE)
