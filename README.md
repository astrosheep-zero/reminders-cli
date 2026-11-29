# reminder — native Reminders CLI and MCP server

`reminder` is a Swift command-line tool and local MCP server for Apple Reminders, built for agents first. It uses private ReminderKit APIs, so a successful build is not proof that every feature works on your macOS version or account. Requires Apple silicon and macOS 26 or later.

- [Installation and MCP client setup](docs/install.md)
- [Architecture](ARCHITECTURE.md)
- [Shared facade and MCP API](docs/facade-api.md)
- [Capabilities and known limitations](docs/coverage.md)

## Acknowledgments and license

Thanks to [xiaofeng-han/apple-mcp](https://github.com/xiaofeng-han/apple-mcp) and [viticci/remctl](https://github.com/viticci/remctl) for architectural and private-API research references. Their repositories were inspected read-only as evidence; their implementations are not vendored or copied here. MCP uses the [official Swift SDK](https://github.com/modelcontextprotocol/swift-sdk).

This project's original code is available under the [MIT license](LICENSE). Dependencies retain their own licenses.

## Install

Homebrew installs a prebuilt arm64 `Reminder.app` and its `reminder` exec wrapper:

```sh
brew install astrosheep-zero/tap/reminder
reminder --version
reminder setup
```

No Swift toolchain, Xcode, or Command Line Tools are needed for the Homebrew build. The binary is ad-hoc signed and not notarized; macOS may require approval under System Settings > Privacy & Security, and upgrades may require running `reminder setup` again. See [installation](docs/install.md) for the app layout, source builds, archive packaging, and MCP configuration.

## Agent discovery

`reminder --version` prints the version. `--json` returns the version and build ID without starting a worker:

```sh
reminder --version --json
```

```json
{"status":"ok","result":{"kind":"version","version":"0.3.0","buildID":"…"},"warnings":[]}
```

Help has two tiers:

```sh
reminder --help                 # concise command list and global options
reminder add --help             # exact options and JSON input schema for one command
reminder sections edit --help --json
```

A subcommand help envelope exposes the exact `inputSchema` from the same registry used to validate and dispatch the call, so agents can discover arguments without reading repository docs:

```json
{"status":"ok","result":{"kind":"help","command":"add","help":"reminder add title\n…","inputSchema":{"type":"object","properties":{…},"required":["title"]}},"warnings":[]}
```

`reminder help <cmd>` is equivalent to `reminder <cmd> --help`. Unknown commands and unknown help topics refuse.

## Permissions

```sh
reminder doctor --json   # bundle, signature and permission status; read-only
reminder setup           # explicit permission request; may show the OS Reminders prompt
```

Only full Reminders access is requested. No Full Disk Access, Automation, Accessibility, Contacts or Location permission is used for normal operation. Coordinates, phone numbers and email addresses are explicit command inputs, never fetched from system stores.

Normal commands never prompt: if access is missing they refuse with exit 3. `setup` is the only prompting command. `doctor` inspects bundle metadata and the static signature without requesting permission; only when full access is already granted does it perform one direct all-zero UUID sentinel read. A successful doctor envelope means a diagnostic report was produced, not that every check passed. Its `readProbe` reports passed/failed/skipped. `setup` uses a 120-second worker deadline; other commands use 30 seconds. Unattended verification never runs `setup` or `doctor` against a live store.

## MCP

`reminder mcp` is a stdio MCP server with the same 35 tools, schemas, validation, worker isolation and output envelopes as the CLI. There is no setup tool and no permission prompt at startup; run `reminder setup` explicitly first.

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

For a source build, use the absolute path to `dist/reminder`. Keep stdout reserved for protocol messages; diagnostics go to stderr. See the [complete facade and MCP contract](docs/facade-api.md).

## Commands

Every command accepts `--json`. Options take a separate argument, never `--flag=value`; JSON booleans are real `true`/`false`. Unknown options, unknown JSON fields, missing positional values, missing version or confirmation, and invalid enum values refuse. Put `--` before dash-prefixed positional text. JSON is inline and shell-quoted; there is no arbitrary selector or native RPC escape hatch.

```sh
reminder find --text 'rent' --list 'Home' --limit 20 --json
reminder show REMINDER_UUID --json
reminder add 'Buy milk' --fields-json '{"priority":"high","tags":["shopping"],"flagged":true}'
reminder edit REMINDER_UUID --version VERSION --set-json '{"notes":"oat milk","flagged":false}' --clear due,location
reminder done REMINDER_UUID --version VERSION
reminder delete REMINDER_UUID --version VERSION
reminder deleted --json
reminder restore REMINDER_UUID
reminder image REMINDER_UUID IMAGE_UUID --json
```

```sh
reminder lists --json
reminder lists add 'Work' --fields-json '{"color":"blue","icon":"briefcase","pinned":true}'
reminder lists edit LIST_UUID --set-json '{"name":"New work"}' --clear color,icon
reminder lists clear-completed LIST_UUID --yes
reminder lists delete LIST_UUID --yes
reminder groups add 'Projects'
reminder groups delete GROUP_UUID --yes
reminder sections --list LIST_UUID
reminder sections add 'Next' --list LIST_UUID
reminder sections edit SECTION_UUID --list LIST_UUID --set-json '{"name":"Later","position":{"kind":"after","value":"OTHER_SECTION_UUID"}}'
reminder tags
reminder tags edit old --set-json '{"name":"new"}'
reminder smart-lists add 'Flagged' --fields-json '{"filters":[{"kind":"flagged","value":true}]}'
reminder smart-lists edit SMART_UUID --set-json '{"match":"any"}'
reminder templates
reminder templates use TEMPLATE_UUID --name 'This week'
```

Reminder create takes a positional title and optional `--list`; `--fields-json` excludes both. If the list is omitted, Core inherits the parent's list or selects the unique default. Edits are sparse: omitted fields stay unchanged, `--set-json` explicitly sets values (including empty strings, empty arrays and `false`), and `--clear field,field` explicitly clears. Null is not a clearing instruction. Clearing title or list is invalid. List edits are sparse merges; clear appearance or grouping only with `--clear color,icon,group`.

IDs match case-insensitively; container and member names match exactly. Reminder title references use the native title-equals predicate, and tag names use native label matching. Ambiguous reminder or container names refuse. Version tokens come from the most recent `show`/`find` or mutation result. The check is optimistic read/check/save, not atomic cross-device compare-and-swap.

## Output, exit codes and uncertainty

`--json` writes one envelope to stdout, including parser failures and help. Diagnostics use stderr. Optional result and error members are omitted when absent; `warnings` is always an array:

```json
{"status":"ok","result":{"kind":"reminders","reminders":[]},"warnings":[]}
{"status":"failed","error":{"code":"conflict","message":"…","affectedIDs":[]},"warnings":[]}
{"status":"unknown","error":{"code":"outcomeUnknown","message":"…","affectedIDs":[]},"warnings":["Do not blindly retry writes."]}
```

Exit codes:

- `0` success
- `1` `invalidInput`
- `2` `notFound`, `ambiguous`, `conflict`
- `3` `permission`, `sandbox`
- `4` `unsupported`
- `5` `outcomeUnknown`
- `6` `backend`, `io`, `internal`

A worker timeout or crash after `mutationStarted`, a missing or malformed final answer, or an unconfirmed multi-step write produces exit 5: the operation may have happened. Inspect returned IDs and current state first. There are no automatic retries. Parent deletion explicitly includes known children in one save. Human mode prints concise rows or diagnostic lines; use `--json` for every field.

Deletion history lives in `~/Library/Application Support/RemindersCLI/deleted.json` with restrictive permissions, a cross-process lock and atomic replacement. Intent is persisted before native deletion. `deleted` means only records this tool deleted, never all-system Recently Deleted. Restore needs the saved destination or an explicit `--list`. The journal does not guarantee indefinite recovery or container reconstruction, and there is no permanent purge.

## Typed JSON

Public enum values are objects with a `kind` discriminator and named payload fields; an unlabeled payload is named `value`, never Swift's `_0`. CLI and MCP share these shapes. Dates preserve civil components instead of converting through time zones:

```json
{"due":{"kind":"date","value":{"year":2030,"month":2,"day":3}}}
{"due":{"kind":"localDateTime","value":{"year":2030,"month":2,"day":3},"hour":9,"minute":30,"second":0}}
```

Repeat requires a due date. Frequencies are `hourly/daily/weekly/monthly/yearly`; weekday numbers run Sunday=1 through Saturday=7. Omit the end for indefinite repetition, or use `{"kind":"count","value":5}` or `{"kind":"until","value":{"year":2031,"month":1,"day":1}}`. See the [facade API](docs/facade-api.md) for every operation argument, filter shape and result kind.

## Images and current limitations

Ordinary reminder reads, image add and image remove use native attachment metadata only. Only the explicit `reminder image` command reads attachment bytes.

Because the isolated worker disclaims the caller's TCC responsibility, the read is attributed to the packaged `Reminder.app`. Without Full Disk Access for that app, macOS returns `NSCocoaErrorDomain/257`; `reminder image` reports `permission` (exit 3) with instructions to grant Full Disk Access to `Reminder.app` in System Settings > Privacy & Security > Full Disk Access, or:

```sh
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
```

An attachment that is missing or not downloaded from iCloud reports `notFound` (exit 2) and should be downloaded in Reminders before retrying; Full Disk Access does not fix that case. Removing the caller's Full Disk Access does not affect ordinary reminder operations.

Other limits:

- Cross-device iCloud delivery is not verified. A successful save means local acceptance only.
- Private API support depends on the macOS version and account capabilities. Unsupported shapes fail `unsupported` explicitly rather than returning fabricated empty success.
- Search supports native text, list, status, tag and smart-list criteria; unverified date-range encodings are not exposed.
- A smart list containing unknown native filters is read-only and refuses every edit.

The [capabilities reference](docs/coverage.md) lists supported feature families and intentional refusals.

## Architecture

CLI and MCP are peer frontends over one shared Swift facade. The facade registry owns operation names, schemas, validation and typed dispatch. A one-shot disclaimed worker isolates native store access; Core owns typed operations, version checks and the deletion journal; Native is the only layer that touches ReminderKit. See [ARCHITECTURE.md](ARCHITECTURE.md).
