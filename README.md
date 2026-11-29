# reminder

English | [简体中文](README.zh-CN.md)

A pure Swift native macOS app for Apple Reminders. Works both as a CLI and as a local MCP server.

Supports the full Reminders feature set, including scheduled times, recurrence, location triggers, shared lists, tags, sections, and smart lists. Much of this isn't exposed by Apple's public `EventKit`, so `reminder` uses macOS's native `ReminderKit` framework directly.

Connected to Claude, Codex, Cursor, or another agent on your Mac, everyday tasks sync straight to your iPhone, Apple Watch, and CarPlay:

- Drop a recipe or meal plan and add missing ingredients to a native Grocery list (auto-sorted by aisle on iPhone), with items assigned in shared family lists
- Paste a trial receipt or bill email to set a reminder two days before renewal with the cancel link, or set up recurring chores like filter changes and pet meds
- Spin up a trip checklist from a saved template split into sections, or set a `gettingInCar` / location trigger to grab a return package on the way out
- Sort through a backlog of Siri voice reminders: group scattered errands into subtasks, tag them, build smart lists, and clear out stale items

## Install

Requires Apple silicon and macOS 26+:

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
```

Run `reminder setup` once in your terminal to grant Reminders access.

## Usage

### CLI (Claude Code, Codex, Cursor, etc.)

Agents that can run shell commands can query individual command schemas on demand via `--help --json`, saving the context overhead of loading 35 MCP tool schemas on every turn. Add this to `CLAUDE.md` or `AGENTS.md`:

```markdown
Use `/opt/homebrew/bin/reminder` with `--json` to read, create, and organize Apple Reminders.
Run `reminder --help` to list commands, and `reminder <cmd> --help --json` to inspect a command's `inputSchema` before calling it.
If a write exits `5` (`outcomeUnknown`), check current state before retrying.
```

### MCP Server (Claude Desktop, etc.)

The same binary runs as a `stdio` MCP server exposing the same 35 typed tools:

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

A few runtime safeguards keep LLM writes predictable against a live personal Reminders store:

1. Isolated permissions: Only `reminder setup` triggers the macOS permission prompt. Normal CLI and MCP calls run in one-shot isolated worker processes (`responsibility_spawnattrs_setdisclaim`) and exit `3` immediately if access is missing, keeping background agents from hanging on system dialogs.
2. Reversible deletes: Deleted reminders are recorded first in `~/Library/Application Support/RemindersCLI/deleted.json` and can be restored with `reminder restore`.
3. Optimistic versions and explicit uncertainty: Updates check a `version` token against concurrent edits. If a worker times out or crashes mid-write, it exits `5` (`outcomeUnknown`) so the agent checks current state before retrying.

CLI and MCP share one strict JSON schema registry (`--fields-json`, `--set-json`); the LLM handles natural-language parsing while `reminder` handles deterministic reads and writes:

```sh
reminder --version --json
reminder --help
reminder add --help --json
reminder doctor --json
```

## Limitations

- Uses macOS's private `ReminderKit` framework on Apple silicon and macOS 26+; OS updates may affect private API behavior.
- Prebuilt Homebrew binaries use ad-hoc signing (not notarized), so upgrading may require running `reminder setup` again.
- Exporting raw attachment bytes (`reminder image`) requires granting Full Disk Access to `/opt/homebrew/opt/reminder/libexec/Reminder.app`; all other operations (including adding and removing images) only need Reminders access.

## Docs

- [Installation and source builds](docs/install.md)
- [Shared facade, JSON schemas, and MCP API](docs/facade-api.md)
- [Supported capabilities and refusals](docs/coverage.md)
- [Architecture](ARCHITECTURE.md)

## Acknowledgments & License

Private-API and architectural research referenced [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) and [viticci/remctl](https://github.com/viticci/remctl). MCP uses the official [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk).

[MIT License](LICENSE)
