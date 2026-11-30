# CLI reference · v0.5.0

```sh
reminder --help
reminder smart-lists add --help
reminder --version --json
```

Help and version are local; they do not open Reminders. `setup` explicitly requests Reminders access. `doctor` checks the bundle and signature without prompting; its sentinel read runs only when access is already granted. A successful diagnostic envelope does not mean every check passed.

Use `--flag value` or `--flag=value`; use `--` before literal dash-prefixed positionals. Quote spaces in titles, names, and paths. Duplicate scalar flags and conflicting switches are errors. Tags, excluded tags, clears, alerts, recurrence day/month lists, and smart-list priorities accept repeated flags or comma-separated values. Repeat `--image`, `--remove-image`, `--contact-phone`, `--contact-email`, and smart-list `--list` for multiple values; commas in these values are literal. `--list` and `--priority` on ordinary reminder commands are scalar.

## Reminders

- `find [text]` searches open reminders by default. Use positional text or `--text`, not both. `--matching word|prefix|exact` requires text. Filter by `--list <id|name>`, `--tag`/`--tags`, `--exclude-tag`/`--exclude-tags`, and `--tag-match all|any` (included tags default to `all`). Ordinary search supports `--priority none|low|medium|high`, `--[no-]flagged`, `--[no-]urgent`, `--[no-]repeating`, `--has-location`/`--no-location`, and `--has-due`/`--no-due`. Explicit `--completed`/`--no-completed` takes precedence over `--include-completed`.
- Hierarchical filters: `--section <id|name>`/`--no-section`, `--parent <id|title>`/`--top-level`/`--no-parent`, `--subtasks` (same as `--has-parent`), and `--has-children`/`--no-children`. When `--list` is omitted, a resolved `--section` or `--parent` pushes its own list into the search. `--assignee <id|name|me>` is repeatable and matches any listed member; `--unassigned`/`--no-assignee` selects reminders without one and `--has-assignee` selects reminders with one. `me` resolves the current user's participant ID in each joined shared list, and `--assignee <name>` matches members across all shared lists unless `--list` narrows the scope; participant IDs are per-list, so the same person can carry different IDs in different lists.
- `find --today` matches reminders due on the local civil day, both all-day and timed. `--overdue` matches all-day reminders only after their civil day has passed and timed reminders once their wall-clock due time has passed. `--today --overdue` returns their union. These flags conflict with `--due`/`--due-from`/`--due-before`, `--no-due`, and `--smart-list`.
- `find --due <date>` matches all-day and timed reminders on a civil day, or an exact local date-time with a time component. Alternatively, use `--due-from <date>` (inclusive), `--due-before <date>` (exclusive), or both in ascending order. A date-only bound is the start of its civil day. Civil values use `YYYY-MM-DD[THH:MM[:SS]]` without a zone. These date flags conflict with `--no-due`.
- `find --sort due|start|priority|creation|modified|completed|title [--reverse]` orders all matches before `--limit`/`--offset` are applied. `--reverse` requires `--sort`. Ties keep native order. Missing values sort last for date, creation/modified and completed keys even with `--reverse`. Default directions: ascending `due`/`start`/`creation`/`title`, most-recent-first `modified` and `completed`, and `high`→`none` priority.
- `find --smart-list <id|name>` replaces ordinary search criteria, including priority, civil due, section, assignee and hierarchy flags. It can be combined with `--include-completed`, `--sort`/`--reverse`, `--limit` (positive, default 100), or `--offset` (nonnegative, default 0). Sorting hydrates all matching IDs first; without `--sort`, the native ID slice is read as before. Ordinary searches also support pagination; exact priority, section, assignee, hierarchy and civil due filters apply before pagination.
- `show <id|title>... [--subtasks | --include-subtasks]` reads one or more reminders and returns their version tokens. By default it returns only the requested rows; `--subtasks` appends their active subtasks in native order. Exact titles resolve through native lookup; ambiguous references fail. Multi-target results deduplicate the same reminder by case-insensitive ID. Prefer IDs in scripts.
- `add <title>...` creates one reminder per title, sharing options. Without `--list`, it uses the explicit parent's list, then an explicit `--before`/`--after` neighbor's list and container, otherwise the unique default list. Omitted `--section` and `--parent` likewise follow that neighbor; an explicitly supplied container that contradicts the neighbor fails `invalidInput`.
- `edit <id|title>...` changes only the supplied properties on every target in one worker session, merging the receipts. Use `--title` to change the title, `--clear` to clear values, and `--remove-image <image-id>` to remove attachments. `--add-tag`/`--add-tags` and `--remove-tag`/`--remove-tags` add or remove individual tags from the existing set instead of replacing it; they cannot combine with `--tag`/`--clear tag`, and the same tag cannot be added and removed. `--clear due` also clears an omitted `repeat`, `alert` and `urgent`, and an all-day `--due YYYY-MM-DD` clears an omitted `urgent`; an explicit contradiction such as `--clear due --urgent` still fails. Clearable names: `notes,due,start,repeat,alert,location,contact,url,priority,flagged,urgent,completed,tag,parent,section,assignee`. `recurrence`, `alerts`, and `tags` are accepted equivalents for `repeat`, `alert`, and `tag`. You cannot set and clear the same property in one edit. `--expect-version`, `--remove-image` and ordering flags require exactly one target.
- `done <id|title>...`, `undo <id|title>...`, and `delete <id|title>...` complete, uncomplete, and soft-delete. `deleted` lists this tool's journal, not system-wide Recently Deleted. `restore <id>... [--list <list>]` uses the saved or explicitly supplied destination.

`edit`, `done`, `undo`, and `delete` accept optional `--expect-version <token>` for **one** target. A stale token fails with `conflict`; get a fresh token after upgrading. Without the flag, the tool still rechecks the snapshot just before mutation; neither mode is an atomic cross-device compare-and-swap.

### Flat reminder fields

```sh
reminder add 'Water plants' --due 2030-05-09T09:00 --repeat weekly --weekdays thu --alert 30m --tag home
reminder find --priority high --due-from 2030-05-01 --due-before 2030-06-01
reminder find --assignee me --sort due --limit 10
reminder find --parent 'Weekly review' --subtasks --has-children
reminder show 'Weekly review' --subtasks
reminder edit 'Water plants' --notes 'Use rainwater' --no-flagged --clear alert,start
reminder done ID1 ID2 --json
```

- Use `YYYY-MM-DD` for a date, or `YYYY-MM-DDTHH:MM[:SS]` for floating local time. UTC and offset suffixes (`Z`, `+08:00`) are rejected. JSON uses the same civil forms, with seconds on timed values; read-only timestamps are UTC ISO-8601.
- `--priority none|low|medium|high`; `--[no-]flagged`, `--[no-]urgent`, and `--[no-]completed`; `--notes`, `--url`, `--parent`, `--section`, `--assignee`, and one of `--first`, `--last`, `--before <neighbor>`, `--after <neighbor>`.
- A reminder move re-anchors itself: changing `--list`, `--section` or `--parent` without an order option drops the old container's neighbor, and a cross-list move also drops the omitted source `--section`, `--assignee` and subtask `--parent`. Moving a parent to another list takes its subtasks with it in one save.
- `--alert` (also `--alerts`) takes a positive offset such as `30m`, `2h`, `2d`, `1w`, or `1mo`. `--repeat hourly|daily|weekly|monthly|yearly` accepts `--every` (default 1), `--weekdays` (`sun`…`sat`, e.g. `1mon,-1fri`), `--month-days`, `--months`, and either `--count` or `--until YYYY-MM-DD`.
- Use `--car in|out` or `--place <title> --lat <degrees> --lon <degrees>`, with optional `--radius` (meters), `--when arriving|leaving` (default `arriving`), and `--address`. Use explicit `--contact-phone` and/or `--contact-email` for contact triggers.

## Containers

Run a family alone to list it, or `catalog` to read all families. Use `--help` after a family and action for exact flags.

- `lists`: `add`, `edit`, `clear-completed`, `delete`; supports color, icon, group, pin, kind, sort direction (`--reverse | --no-reverse`), and position via `--first`, `--last`, `--before`, or `--after`. `add` requires `--sort` with either direction flag. Changing the sort family without a direction flag resets to that family's default direction; `manual` cannot be reversed. `edit --clear` accepts `color,icon,group`. An omitted `--group` follows the neighbor list's group; an explicit conflicting group fails.
- `sections [--list <list>]`: `add`, `edit`, `delete` require `--list`. `sections add Today --list Work --before Later` creates and orders the section in one native save. `edit` accepts `--name` and one of `--first`, `--last`, `--before`, `--after`; an anchor must be in that list. `--first`/`--last` resolve to that list's edge, and a section already at that edge is a clean no-op. Deleting a section retains its reminders.
- `groups`: `add`, `edit <id|name> --name <new-name>`, `delete`. `tags`: `edit <tag> --name <new-name>`, `delete`. For example, `reminder groups edit Personal --name Home` and `reminder tags edit errands --name shopping`.
- `smart-lists`: `add`, `edit`, `delete`; see the filter flags below.
- `templates`: `add <name> --from-list <list> [--include-completed]`, `use <id|name> [--name <new-list-name>]`, `delete`.

Container deletes and `lists clear-completed` require `-y`/`--yes`.

### Smart-list filters

`smart-lists add <name>` requires at least one filter. `--match all|any` combines filter families (default `all`); `--color` and `--icon` set appearance. The filter families are:

- `--tag`/`--tags`, with optional `--tag-match all|any` (default `all`, requires included tags).
- `--priority`/`--priorities` with `low`, `medium`, or `high`; repeat or use CSV.
- `--flagged` or `--no-flagged`.
- `--list`/`--lists <id|name>`; repeat for a union of lists. Names can contain commas.
- `--no-location` or `--car in|out`, not both.
- One date mode: `--no-due`, `--has-due`, `--due YYYY-MM-DD` (one day), `--due-from YYYY-MM-DD`/`--due-before YYYY-MM-DD` (inclusive start, exclusive end; either or both), or `--due-in <N><h|d|w|mo>`/`--due-past <N><h|d|w|mo>` (one positive offset). Smart-list civil dates do not take times.

`smart-lists edit <id|name>` accepts the same flags and `--name`. Each supplied filter replaces only its own family. `--clear` accepts `color,icon,tag,date,priority,flagged,list,location` (also `tags`, `due`, `priorities`, `lists`). You cannot set and clear the same family in one edit or remove the last filter. See [coverage](coverage.md) for native limitations.

```sh
reminder smart-lists add May --due-from 2030-05-01 --due-before 2030-06-01 --list 'Work, Today' --flagged
reminder smart-lists edit May --priority high --clear flagged
```

## Images

`add` and `edit` accept regular files via `--image`. MIME type is inferred; PNG, JPEG, GIF, WebP, HEIC, HEIF, TIFF, and BMP are recognized, subject to native image validation. Raw input is limited to 16 MiB for the invocation, including copies for multi-target adds. The worker allows 24 MiB of encoded payload per direction.

```sh
reminder image REMINDER_ID IMAGE_ID --out ./photo.jpg --json
```

`--out` atomically writes the bytes and returns `kind`, `fileName`, `contentType`, `byteCount`, and `savedPath`, without base64 data. Without `--out`, use `--json` to get base64 `bytes`; plain text refuses. This explicit read can require [Full Disk Access for `Reminder.app`](install.md#current-limitations). Ordinary reads return attachment metadata, not bytes.

## Batches and partial results

`batch [--file <path>]` reads a UTF-8 JSON array from the file or stdin (16 MiB limit). Each flat object is one operation with an `op` string (e.g. `"sections add"`) and these positional keys:

- `add`: `title`.
- `lists add`, `sections add`, `groups add`, `smart-lists add`, `templates add`: `name`.
- `tags edit` and `tags delete`: `tag` (or `id` if `tag` is absent).
- `image`: `id` and `image-id`.
- `find`, `deleted`, `catalog`, `lists`, `sections`, `groups`, `tags`, `smart-lists`, `templates`: no positional keys.
- Other target operations: `id`. For example, `groups edit` also takes the `name` option.

Other keys are CLI options without `--`; ordering uses `"first":true`, `"last":true`, `"before":"<neighbor>"`, or `"after":"<neighbor>"`. Typed JSON values include strings, numbers for numeric options, booleans for switches, and arrays for multi-value options (strings, or integers for `month-days` and `months`; `assignee` arrays are never comma-split). No nulls, nested objects, or duplicate keys. Use `"yes":true` for confirmation. `"completed":false` or `"no-completed":true` both request the negative switch; `unassigned`, `top-level`, `no-section`, `no-assignee`, `no-parent`, `no-children`, `no-due`, `no-location`, `no-flagged`, `no-urgent`, `no-pinned`, and `no-repeating` also accept `true`. `include-subtasks` mirrors `subtasks`. Do not send both forms of one switch. Image reads in a batch require `--json`; use standalone `image --out` to save a file.

```sh
reminder batch --json <<'JSON'
[
  {"op":"add","title":"Buy milk","due":"2030-05-09","tags":["home","errands"]},
  {"op":"find","text":"Buy milk","no-completed":true,"priority":"none","limit":10}
]
JSON
```

Batches and multi-target commands run sequentially in one worker, stop at the first failure or unknown outcome, and do not roll back earlier saves. Multi-target success merges reminder rows or mutation receipts. On partial stop, the top-level error retains affected IDs from committed items and any known IDs from the stopping item. Inspect the result and current state; do not blindly replay writes.

## Text, JSON, and exit status

Text `find` and `show` start each reminder with its ID, completion checkbox and title, followed by available `due`/`start`, priority, flag, urgency, tags, list name and ID, and version. Non-empty notes, URL, recurrence, alerts, location, contact, parent/section/assignee names and IDs, and order references, image metadata, child IDs and timestamps appear on indented lines. A subtask whose parent is also in the output is prefixed with `  ↳ ` and its details are indented with it. List text shows `[groceries]`, `group=<name> (<id>)`, and non-manual `sort=<family>[:reverse]`. These names are display-only: `--json` rows keep flat IDs. Use `--json` rather than parsing the text lines.

`--json` writes one envelope to stdout: `{"status":"ok|failed|unknown","result":…,"error":…,"warnings":[]}`. `result` and `error` are omitted when absent. Results have a `kind` discriminator. Mutation results put `affectedIDs`, `reminders`, `lists`, and `count` inside `mutation`. Errors contain `code`, `message`, `affectedIDs`, and, when available, `underlyingCode`.

Reminder rows (`result.reminders[]` for `find` and `show`) have top-level keys such as `id`, `title`, `listID`, `completed`, `alerts`, and `version`. List rows (`result.lists[]` for `lists`) likewise expose `id`, `name`, `pinned`, `isDefault`, and `members` directly. The same record shapes appear under `result.catalog` and `result.mutation` where applicable. Mutation results include `count` (the number of affected IDs). Absent optional properties are omitted.

A batch returns `kind:"batch"`, `completedCount` (successful items), `totalCount`, and zero-based `items` with status, result/error, warnings, and `mutated` (entered the mutation boundary, not proof of success). Skipped items are not in `items`. Worker diagnostics go to stderr.

- `0` success; `1` invalid input; `2` not found, ambiguous, or conflict.
- `3` permission or sandbox; `4` unsupported; `5` outcome unknown; `6` backend, I/O, or internal error.
