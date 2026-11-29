# reminder

English | [简体中文](README.zh-CN.md)

Native Apple Reminders CLI and local MCP server in Swift, built for AI agents on macOS.

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
```

Requires Apple silicon and macOS 26+. Installs a prebuilt `arm64` bundle — no Xcode, Swift toolchain, or Command Line Tools needed.

## What You Can Use It For

You already have an AI open on your Mac all day, while Apple Reminders syncs straight to your iPhone lock screen, Apple Watch, CarPlay, and family shared lists. Once connected, just talk in plain language:

- **Recipes straight to your grocery list**: *"I'm making shakshuka and stir-fry this weekend — we already have eggs and soy sauce, add the missing ingredients with quantities to my 'Groceries' list and assign milk to Alex."* — Writes directly into a native Reminders Grocery list (auto-sorted by aisle on your iPhone) with shared-list assignees.
- **Trials, bills, and recurring life admin**: *"This free trial renews on Dec 12 for $99 — remind me 2 days early with the cancellation URL; also set recurring reminders to swap the water filter every 6 months and give the cat flea meds on the 15th."* — Paste an email or receipt into your terminal/chat instead of clicking through calendar and repeat menus.
- **Trip packing & car/location triggers**: *"Flying to Tokyo next Friday for four days — create a list from my 'Packing' template split into 'Docs & Tech', 'Clothes', and 'Before Leaving Home' sections, and remind me when I get in the car tomorrow to grab the return package."* — Uses native templates, list sections, and `gettingInCar` / geofence triggers.
- **Cleaning up a 200-item Siri inbox**: *"Go through my default Reminders inbox: group scattered errands into subtasks, tag `#errands`, `#bills`, and `#reading`, create a 'Weekend Errands' smart list, and clear out obviously dead items — show me what you deleted."* — Every delete is journaled locally before saving, so anything removed by mistake can be restored.

## Why Not AppleScript, Shortcuts, or EventKit?

- **Modern Reminders support**: Apple never updated public `EventKit` or `AppleScript` for post-2019 Reminders features. Tools built on public APIs cannot read or edit `#tags`, subtasks, list sections, list groups, smart lists, templates, early alerts, urgent flags, grocery lists, or vehicle/location triggers. `reminder` uses native `ReminderKit` directly — without scraping private SQLite tables behind `remindd`'s back.
- **Built so LLMs won't wreck your tasks or hang in the background**:
  - **Zero unexpected permission prompts**: Only `reminder setup` can trigger the macOS Reminders prompt. Every normal CLI or MCP call runs in a one-shot disclaimed worker process (`responsibility_spawnattrs_setdisclaim`) and exits immediately (`exit 3`) if unauthorized, never hanging a headless agent.
  - **Undoable deletes (`deleted` / `restore`)**: Before any reminder is deleted, its state is locked and written to `~/Library/Application Support/RemindersCLI/deleted.json`. If an agent deletes the wrong item, `reminder restore` brings it back. There is no permanent purge command, and system-wide *Recently Deleted* is never touched.
  - **No silent overwrites or blind duplicate retries**: Edits require optimistic `version` tokens. If a worker times out or crashes after starting a write, it returns `outcomeUnknown` (`exit 5`) telling the agent to inspect current state instead of blindly retrying. Smart lists containing unrecognized system filters stay read-only rather than getting overwritten.

## Connect Your AI

### Option 1: Coding & Terminal Agents (Claude Code, Codex, Cursor, Pi, etc.)

No MCP server needed — instead of loading 35 tool schemas into every conversation turn, drop these lines into your `CLAUDE.md`, `AGENTS.md`, or skill file so the agent discovers schemas on demand:

```markdown
Use `/opt/homebrew/bin/reminder` with `--json` to read, create, and organize Apple Reminders.
Run `reminder --help` to list commands, and `reminder <cmd> --help --json` to inspect a command's exact `inputSchema` before calling unfamiliar commands.
Never blindly retry a write that exits `5` (`outcomeUnknown`); inspect current state first.
```

### Option 2: MCP Clients (Claude Desktop, etc.)

The same binary runs a `stdio` MCP server (built on the official `modelcontextprotocol/swift-sdk`) exposing all 35 typed tools:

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

Run `reminder setup` in your terminal once beforehand — `reminder mcp` never prompts for permissions on startup.

## What's Supported

All 35 operations share one schema and validation layer across CLI and MCP:

- **Reminders & fields**: Native search and pagination (by text, list, status, `#tags`, or smart list); create, sparse edit, complete/uncomplete, soft delete, restore; notes, URLs, priority, flagged, urgent, timezone-safe civil dates/times, early alerts, recurrence, subtasks, section placement and ordering, location/vehicle triggers, contact triggers, shared-list assignees, and image attachments.
- **Containers & tags**: Lists (create, rename, color/icon, pin, grocery mode, sort, reorder, clear completed, delete), folder groups, list sections (single-save rename and reorder), and global tags (counts, rename/merge, remove).
- **Smart lists & templates**: Read matched reminders from smart lists, create and sparsely edit native smart-list filter rules, save lists as templates, and instantiate new lists from templates.
- **Diagnostics**: `reminder doctor --json` checks bundle identity, signature, authorization, and store read health without prompting.

## Agent Wire Protocol (Why CLI Uses Strict JSON)

`reminder` is designed for agents to call deterministically, not as human-typed shorthand like `--due "next friday"`. CLI and MCP share identical typed JSON shapes (civil calendar dates never drift across time zones, and edits separate `set` from `clear`), and agents can query any subcommand's exact JSON Schema locally without external docs:

```sh
reminder --version --json
reminder --help
reminder add --help --json
reminder sections edit --help --json
reminder doctor --json
```

Exit codes are deterministic: `0` ok, `1` invalidInput, `2` notFound / ambiguous / conflict, `3` permission / sandbox, `4` unsupported, `5` outcomeUnknown, `6` backend / io / internal. Full schemas, CLI option rules, and MCP tool names live in [docs/facade-api.md](docs/facade-api.md).

## Notes & Limitations

- **macOS 26+ & private framework**: Uses private `ReminderKit` APIs on Apple silicon. Capabilities that change across macOS releases or account types fail explicitly with `unsupported` rather than returning fake empty results.
- **Ad-hoc signature**: Prebuilt Homebrew builds are ad-hoc signed (not notarized). Upgrading may require running `reminder setup` again. Installing via Homebrew does not set browser quarantine; manually downloading the `.tar.gz` in a browser may require approval in *System Settings > Privacy & Security*.
- **Exporting attachment bytes (`reminder image`)**: Normal reads and adding/removing images only need Reminders access. Reading raw attachment bytes via `reminder image` requires granting Full Disk Access to `/opt/homebrew/opt/reminder/libexec/Reminder.app` (when missing, the error output includes the direct System Settings command).
- **Local save vs. iCloud**: A successful write confirms local acceptance on this Mac, not cross-device iCloud sync completion.

## Documentation

- [Installation, source builds, and MCP setup](docs/install.md)
- [Shared facade, JSON schemas, and MCP API](docs/facade-api.md)
- [Supported capabilities and intentional refusals](docs/coverage.md)
- [Architecture and worker isolation](ARCHITECTURE.md)

## Acknowledgments & License

Thanks to [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) and [viticci/remctl](https://github.com/viticci/remctl) for architectural and private-API research references (inspected read-only as evidence; no code is vendored or copied). MCP support uses the [official Swift SDK](https://github.com/modelcontextprotocol/swift-sdk).

MIT License — see [LICENSE](LICENSE). Third-party dependencies retain their own licenses.
