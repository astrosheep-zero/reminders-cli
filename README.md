# reminder

English | [简体中文](README.zh-CN.md)

A macOS CLI and local MCP server for Apple Reminders, written in Swift.

When Apple rebuilt Reminders in iOS 13 / macOS 10.15, most of the new data model never made it into public `EventKit` or `AppleScript`. Tools built on public APIs can create basic dated items, but they cannot read or edit `#tags`, subtasks, list sections, list groups, smart lists, templates, grocery lists, early alerts, or car triggers.

`reminder` talks to macOS's native `ReminderKit` framework directly (without reading or mutating private SQLite files behind `remindd`), exposing the full model over both CLI and MCP so an AI agent on your Mac can handle everyday Reminders tasks that sync to your iPhone, Apple Watch, and CarPlay:

- Drop a recipe or meal plan and add missing ingredients to a native Grocery list (auto-sorted by aisle on iPhone), with items assigned in shared family lists
- Paste a trial receipt or bill email to set a reminder two days before renewal with the cancel link, or set up recurring chores like filter changes and pet meds
- Spin up a trip checklist from a saved template split into sections, or set a `gettingInCar` / location trigger to grab a return package on the way out
- Sort through a backlog of Siri voice reminders: group scattered errands into subtasks, tag them, build smart lists, and clear out stale items

## Install

Requires Apple silicon and macOS 26 or later. Homebrew installs a prebuilt `arm64` app bundle (no Xcode, Swift toolchain, or Command Line Tools needed):

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
```

Installation never launches the app or triggers permission dialogs. Run `reminder setup` once in your terminal to grant Reminders access.

## Usage

### With Terminal / Coding Agents (Claude Code, Codex, Cursor, etc.)

Agents that can run shell commands don't need an MCP server holding 35 tool schemas in context on every turn. Point your `CLAUDE.md`, `AGENTS.md`, or skill file at the binary and let the agent inspect schemas on demand:

```markdown
Use `/opt/homebrew/bin/reminder` with `--json` to read, create, and organize Apple Reminders.
Run `reminder --help` to list commands, and `reminder <cmd> --help --json` to inspect a command's `inputSchema` before calling it.
If a write exits `5` (`outcomeUnknown`), check current state before retrying.
```

### As an MCP Server (Claude Desktop, etc.)

The same binary runs a `stdio` MCP server built on the official `modelcontextprotocol/swift-sdk`, exposing the same 35 typed tools:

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

Giving an LLM write access to a live personal task store has a few predictable failure modes:

1. No background permission hangs. Only `reminder setup` can prompt macOS TCC. Every normal CLI or MCP call spawns a one-shot disclaimed worker (`responsibility_spawnattrs_setdisclaim`) and exits `3` immediately if access is missing.
2. Reversible deletes. Before deleting any reminder, its state is written under a file lock to `~/Library/Application Support/RemindersCLI/deleted.json` so `reminder restore` can bring it back. There is no permanent purge command, and system-wide *Recently Deleted* is untouched.
3. Optimistic versions and explicit uncertainty. Mutations require a current `version` token. If a worker times out or crashes after starting a write, it exits `5` (`outcomeUnknown`) rather than letting the caller blindly retry and create duplicates. Smart lists containing unrecognized system filter data are treated as read-only so edits cannot corrupt them.

CLI flags take strict JSON (`--fields-json`, `--set-json`) rather than human shorthands like `--due tomorrow`. Natural-language parsing is already the model's job; the CLI acts as a deterministic wire interface sharing one schema registry with MCP:

```sh
reminder --version --json
reminder --help
reminder add --help --json
reminder doctor --json
```

## Scope and Limitations

Covers 35 operations across CLI and MCP: native search and pagination, subtasks, notes/URLs, priority/flagged/urgent, timezone-independent civil dates and times, early alerts, recurrence, location and car triggers, contact triggers, shared-list assignees, image attachments, lists, folder groups, list sections, tags, smart lists, and templates. Full details are in [docs/coverage.md](docs/coverage.md) and [docs/facade-api.md](docs/facade-api.md).

Current limitations:

- Relies on private `ReminderKit` APIs on Apple silicon and macOS 26+. Features unavailable on a given OS version or account fail explicitly with `unsupported` instead of returning empty success.
- Prebuilt Homebrew binaries use ad-hoc signing (not notarized). Upgrading may require re-running `reminder setup`. Browser downloads of the `.tar.gz` archive may require approval under *System Settings > Privacy & Security* (`brew install` does not set browser quarantine).
- Normal reads and adding/removing images only require Reminders permission. Reading raw attachment bytes with `reminder image` requires granting Full Disk Access to `/opt/homebrew/opt/reminder/libexec/Reminder.app` (the error message prints the System Settings shortcut).
- A successful save confirms local persistence on this Mac, not completion of remote iCloud sync.

## Docs

- [Installation and source builds](docs/install.md)
- [Shared facade, JSON schemas, and MCP API](docs/facade-api.md)
- [Supported capabilities and refusals](docs/coverage.md)
- [Architecture](ARCHITECTURE.md)

## Acknowledgments & License

Architectural and private-API research referenced [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) and [viticci/remctl](https://github.com/viticci/remctl) (read-only; no code is copied or vendored). MCP uses [modelcontextprotocol/swift-sdk](https://github.com/modelcontextprotocol/swift-sdk).

[MIT License](LICENSE)
