# CLI reference · v0.4.0

```sh
reminder --help
reminder sections add --help
reminder --version --json
```

Help and version are local; they do not open Reminders. `setup` explicitly requests Reminders access. `doctor` checks the bundle and signature without prompting; its sentinel read runs only when access is already granted. A successful diagnostic envelope does not mean every check passed.

Use `--flag value` or `--flag=value`; use `--` before literal dash-prefixed positionals. Quote spaces in titles, names, and paths. Duplicate scalar flags and conflicting switches are errors. Repeat `--tag`, `--exclude-tag`, `--clear`, `--alert`, `--image`, `--remove-image`, `--contact-phone`, and `--contact-email`, or supply comma-separated values. `--tags` and `--exclude-tags` are aliases.

## Reminders

- `find [text]` searches open reminders by default. Use positional text or `--text`, not both. Text matching is `--matching word|prefix|exact`; filters include `--list`, tags, `--tag-match all|any`, `--limit`, and `--offset`. `--smart-list` replaces ordinary search criteria. `--include-completed` includes completed items; explicit `--completed` or `--no-completed` takes precedence for ordinary search. Other switches: `--[no-]flagged`, `--[no-]urgent`, `--[no-]repeating`, `--has-location`/`--no-location`, `--has-due`/`--no-due`.
- `show <id|title>...` reads one or more reminders and returns their version tokens. Exact titles resolve through native lookup; ambiguous references fail. Prefer IDs in scripts.
- `add <title>...` creates one reminder per title, sharing options. Without `--list`, it uses the parent's list if supplied, otherwise the unique default list.
- `edit <id|title>` changes only supplied fields. Use `--title` to rename, `--clear` to clear fields, and `--remove-image <image-id>` to remove attachments. Clearable fields: `notes,due,start,recurrence,alerts,location,contact,url,priority,flagged,urgent,completed,tags,parent,section,assignee`.
- `done <id|title>...`, `undo <id|title>...`, and `delete <id|title>...` complete, uncomplete, and soft-delete. `deleted` lists this tool's journal, not system-wide Recently Deleted. `restore <id>... [--list <list>]` uses the saved or explicitly supplied destination.

`edit`, `done`, `undo`, and `delete` accept optional `--expect-version <token>` for **one** target. A stale token fails with `conflict`. Without the flag, the tool still rechecks the snapshot just before mutation; neither mode is an atomic cross-device compare-and-swap.

### Flat reminder fields

```sh
reminder add 'Water plants' --due 2030-05-09T09:00 --repeat weekly --weekdays thu --alert 30m --tag home
reminder edit 'Water plants' --notes 'Use rainwater' --no-flagged --clear start
reminder done ID1 ID2 --json
```

- Use `YYYY-MM-DD` for a date, or `YYYY-MM-DDTHH:MM[:SS]` for floating local time. UTC and offset suffixes (`Z`, `+08:00`) are rejected. JSON uses the same civil forms, with seconds on timed values; read-only timestamps are UTC ISO-8601.
- `--priority none|low|medium|high`; `--[no-]flagged`, `--[no-]urgent`, and `--[no-]completed`; `--notes`, `--url`, `--parent`, `--section`, `--assignee`, `--before` or `--after`.
- `--alert` takes a positive offset such as `30m`, `2h`, `2d`, `1w`, or `1mo`. `--repeat hourly|daily|weekly|monthly|yearly` accepts `--every` (default 1), `--weekdays` (`sun`…`sat`, e.g. `1mon,-1fri`), `--month-days`, `--months`, and either `--count` or `--until YYYY-MM-DD`.
- Use `--car in|out` or `--place <title> --lat <degrees> --lon <degrees>`, with optional `--radius` (meters), `--when arriving|leaving` (default `arriving`), and `--address`. Use explicit `--contact-phone` and/or `--contact-email` for contact triggers.

## Containers

Run a family alone to list it, or `catalog` to read all families. Use `--help` after a family and action for exact flags.

- `lists`: `add`, `edit`, `clear-completed`, `delete`; supports color, icon, group, pin, kind, sort, and position. `edit --clear` accepts `color,icon,group`.
- `sections [--list <list>]`: `add`, `edit`, `delete` require `--list`. `sections add Today --list Work --before Later` creates and orders the section in one native save. `edit` accepts `--name`, `--before`, or `--after`; an anchor must be in that list. Deleting a section retains its reminders.
- `groups`: `add`, `rename`, `delete`. `tags`: `rename`, `delete`. Rename takes the old reference and the new name as two arguments.
- `smart-lists`: `add`, `edit`, `delete`. `--filters` takes a JSON array; add requires it. `--match all|any` combines filters; appearance flags are `--color` and `--icon`.
- `templates`: `add <name> --from-list <list> [--include-completed]`, `use <id|name> [--name <new-list-name>]`, `delete`.

Container deletes and `lists clear-completed` require `-y`/`--yes`. For example, to create a smart list with an inclusive `from` and exclusive `before` date range:

```sh
reminder smart-lists add May --filters '[{"kind":"date","value":{"kind":"range","from":"2030-05-01","before":"2030-06-01"}}]'
```

Other smart filter kinds include `tags` (`value` array and `match`), `priorities` (`value` array), `flagged` (`value` boolean), `lists` (`value` array), and `location` (`value` of `none`, `gettingInCar`, or `gettingOutOfCar`). See [coverage](coverage.md) for native limitations.

## Images

`add` and `edit` accept regular files via `--image`. MIME type is inferred; PNG, JPEG, GIF, WebP, HEIC, HEIF, TIFF, and BMP are recognized, subject to native image validation. Raw input is limited to 16 MiB for the invocation, including copies for multi-target adds. The worker allows 24 MiB of encoded payload per direction.

```sh
reminder image REMINDER_ID IMAGE_ID --out ./photo.jpg --json
```

`--out` atomically writes the bytes and returns `kind`, `fileName`, `contentType`, `byteCount`, and `savedPath`, without base64 data. Without `--out`, use `--json` to get base64 `bytes`; plain text refuses. This explicit read can require [Full Disk Access for `Reminder.app`](install.md#current-limitations). Ordinary reads return attachment metadata, not bytes.

## Batches and partial results

`batch [--file <path>]` reads a UTF-8 JSON array from the file or stdin (16 MiB limit). Each object is one operation. Use CLI flag names without `--`, booleans for switches, and e.g. `title` for `add`, `id` for a target, `name` for container creation, `new-name` for a rename's second argument, or `image-id` for an image ID. Container actions use spaced names such as `"sections add"`; confirmations use `"yes":true`. Image reads in a batch require `--json`; use standalone `image --out` to save a file.

```sh
reminder batch --json <<'JSON'
[
  {"op":"add","title":"Buy milk","due":"2030-05-09","tags":["home","errands"]},
  {"op":"find","text":"Buy milk","completed":false,"limit":10}
]
JSON
```

Batches and multi-target commands run sequentially in one worker, stop at the first failure or unknown outcome, and do not roll back earlier saves. Multi-target success merges reminder rows or mutation receipts. On partial stop, the top-level error retains affected IDs from committed items and any known IDs from the stopping item. Inspect the result and current state; do not blindly replay writes.

## JSON and exit status

`--json` writes one envelope to stdout: `{"status":"ok|failed|unknown","result":…,"error":…,"warnings":[]}`. `result` and `error` are omitted when absent. Results have a `kind` discriminator. Mutation results put `affectedIDs`, `reminders`, `lists`, and `count` inside `mutation`. Errors contain `code`, `message`, `affectedIDs`, and, when available, `underlyingCode`.

A batch returns `kind:"batch"`, `completedCount` (successful items), `totalCount`, and zero-based `items` with status, result/error, warnings, and `mutated` (entered the mutation boundary, not proof of success). Skipped items are not in `items`. Worker diagnostics go to stderr.

- `0` success; `1` invalid input; `2` not found, ambiguous, or conflict.
- `3` permission or sandbox; `4` unsupported; `5` outcome unknown; `6` backend, I/O, or internal error.
