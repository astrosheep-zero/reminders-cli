# Shared facade and MCP API

CLI and MCP are peer frontends over `ReminderFacade`. MCP uses the official `modelcontextprotocol/swift-sdk` **0.12.1**, not a handwritten JSON-RPC implementation or a CLI subprocess wrapper. Run `reminder mcp` for stdio. Keep stdout exclusively for the SDK protocol; worker diagnostics go to stderr.

## Boundaries

- `FacadeOperations.definitions` is the single registry for operation names, positional arguments, CLI option adaptation, summaries, input schemas and typed dispatch closures. `Schema` generates discovery schemas and validates/converts the same shapes at invocation time.
- `FacadeOperations.prepare(_:arguments:)` returns a typed `WorkerRequest` directly. There is no out-of-band projection string; catalog scope and optional list references travel in the typed Core command/result. Unknown operations, unknown/nested fields, wrong primitive types, nulls, missing arguments and false required confirmations refuse before Runtime dispatch.
- `RemindersFacade.call(_:arguments:)` is the cancellable async entry. The CLI's blocking `execute(_:cancellation:)` shares the same serial dispatch queue, Runtime execution and output mapping. Do not call the blocking entry from an SDK handler.
- `WorkerComposition` is the worker-side boundary: it composes typed Core operations with the injected backend. Production injects Native only in the same executable's internal `--worker` branch. Core remains independent of the SDK and Runtime remains independent of Core.
- Worker `Command`, `Change`, `WorkerRequest` and `WorkerResponse` Codable representations are internal transport details, not public JSON syntax. Native's creation-to-patch mapping constructs typed patches directly, without JSON round-trips or dependence on synthesized `_0` layout. No generic native RPC or selector input is exposed.

Each worker handles exactly one request. Build identity checks, disclaimed spawn, bounded pipes and deadlines, version checks, journal-before-delete, native preflight and request-owned receipts remain in force. There is no direct-Native fallback and no automatic write retry.

## Version and help discovery

`reminder --version` and `reminder version` answer locally without spawning a worker. `--json` returns:

```json
{"status":"ok","result":{"kind":"version","version":"0.3.0","buildID":"…"},"warnings":[]}
```

Extra arguments refuse. Development builds use a deterministic development build ID; packaged builds use a unique `ReminderBuildID`.

Global help is concise: usage, the command list, `setup` and `mcp`, global options (`--json`, `--help`, `--version`), the exit-code summary and a pointer to subcommand help. It does not refer to repository-local files.

Subcommand help is available as `reminder <cmd> --help`, `reminder <group> <action> --help`, or `reminder help <cmd> [<action>]`, with optional `--json`. For a facade command the JSON envelope carries the exact registry schema:

```json
{"status":"ok","result":{"kind":"help","command":"add","help":"reminder add title\n…\nInput JSON Schema:\n{…}","inputSchema":{"type":"object","properties":{…},"required":["title"]}},"warnings":[]}
```

`help` contains the rendered text form; `inputSchema` is the same object used to validate the call. `setup` and `mcp` help have no `inputSchema`. An unknown command or help topic refuses.

## Tool discovery

The SDK negotiates MCP **2025-11-25**, advertises tools only, and registers `tools/list` and `tools/call`. The server version is the bundle version (`0.3.0` in release builds). There are no permission-requesting resources or prompts. The tool list is a single page; an unknown cursor is rejected.

There are **35 tools**, with typed object schemas, required properties, closed nested objects, enum variants, descriptions and conservative annotations:

- Diagnostics: `doctor`
- Reminders: `find`, `show`, `add`, `edit`, `done`, `delete`, `deleted`, `restore`, `image`
- Catalog reads: `catalog`, `lists`, `groups`, `sections`, `tags`, `smart_lists`, `templates`
- Lists: `lists_add`, `lists_edit`, `lists_delete`, `lists_clear_completed`
- Groups: `groups_add`, `groups_edit`, `groups_delete`
- Sections: `sections_add`, `sections_edit`, `sections_delete`
- Tags: `tags_edit`, `tags_delete`
- Smart lists: `smart_lists_add`, `smart_lists_edit`, `smart_lists_delete`
- Templates: `templates_add`, `templates_use`, `templates_delete`

`setup` is deliberately not a tool. Invoke CLI `reminder setup` explicitly when permission is needed; no ordinary operation or MCP startup requests it. `doctor` may perform the sentinel UUID read only when full access is already granted, and a successful diagnostic envelope does not mean every check passed. `deleted` reconciles and prunes the persistent tool journal, so it is marked destructive and neither read-only nor idempotent. Reads are read-only and idempotent; additive operations are non-destructive without a replay guarantee. Edits, renames, moves, completion and deletion are conservatively destructive and non-idempotent. These hints describe effects, not authorization.

CLI names use spaces and hyphens (`smart-lists edit`); MCP names replace both with underscores (`smart_lists_edit`). CLI retains all command families and image-file adaptation. `--help` derives documentation from the shared registry.

CLI options always take a separate argument (never `--flag=value`), boolean filter flags take literal `true` or `false` (`--include-completed` is a switch), and `--` separates dash-prefixed positional text. `--json` writes one envelope to stdout (including parser errors and help) while diagnostics go to stderr. CLI exit codes are `0` (`ok`), `1` (`invalidInput`), `2` (`notFound`, `ambiguous`, `conflict`), `3` (`permission`, `sandbox`), `4` (`unsupported`), `5` (`outcomeUnknown`), and `6` (`backend`, `io`, `internal`).

## Stable JSON values

Public enums are objects with `kind`. An unlabeled associated value is named `value`, never `_0`. Objects with named fields keep those field names. Empty cases need only `kind`. Null is not a clearing instruction.

```json
{"kind":"date","value":{"year":2030,"month":2,"day":3}}
{"kind":"localDateTime","value":{"year":2030,"month":2,"day":3},"hour":9,"minute":30,"second":0}
{"kind":"before","value":"NEIGHBOR_ID"}
{"kind":"after","value":"NEIGHBOR_ID"}
{"kind":"count","value":5}
{"kind":"until","value":{"year":2031,"month":1,"day":1}}
{"kind":"place","title":"Station","latitude":31.2,"longitude":121.5,"radius":100,"when":"arriving"}
{"kind":"gettingInCar"}
{"kind":"gettingOutOfCar"}
```

Editable due/start dates are Gregorian civil components, not UTC instants. Place alerts optionally include `address`; `when` is `arriving` or `leaving`. Contact alerts are `{"phones":[…],"emails":[…]}` from explicit inputs, never a Contacts lookup.

Recurrence is `{frequency, interval, weekdays, monthDays, months, end?}`. Frequency is `hourly/daily/weekly/monthly/yearly`; weekdays contain `{day, ordinal?}` with Sunday=1 through Saturday=7. `end` uses count or until above. Early alerts contain `{before, unit}`; units are `minutes/hours/days/weeks/months`. Core validation still enforces date, range, recurrence, urgent and relationship restrictions.

Smart filters use these stable shapes. Each native family may occur only once in a definition, and unknown native filters are output-only:

```json
[
  {"kind":"tags","value":["work"],"match":"any"},
  {"kind":"date","value":{"kind":"any"}},
  {"kind":"date","value":{"kind":"range","from":{"year":2030,"month":1,"day":1},"before":{"year":2030,"month":2,"day":1}}},
  {"kind":"date","value":{"kind":"relative","past":0,"future":7,"unit":"days"}},
  {"kind":"priorities","value":["high","medium"]},
  {"kind":"flagged","value":true},
  {"kind":"lists","value":["LIST_ID"]},
  {"kind":"location","value":"gettingInCar"}
]
```

Date filters also model `none`. Relative ranges require nonnegative counts, exactly one of `past`/`future` positive, and units `hours/days/weeks/months`; priority filters accept only `low/medium/high`. Invalid counts or priority `none` fail `invalidInput`. Location filter strings are only `none/gettingInCar/gettingOutOfCar`. Arbitrary time windows, overdue-only filters and coordinate-free place variants are not writable. An output-only opaque filter is `{kind:"unknown",key,payload}` with a base64 payload. Such filters are preserved on read, excluded from writable discovery schemas and refused on submission; a smart list containing them cannot be edited.

## Operation arguments

Reminder operations:

- `find`: optional query fields directly at top level; no `query` wrapper.
- `show`: `id` (ID or native title-equals match).
- `add`: `title`; optional `list`, `fields`, `images`; an omitted list inherits the parent or uses the unique default.
- `edit`: `id`, `version`, optional `set`, `clear`, `images`, `removeImageIDs`; at least one change.
- `done`: `id`, `version`, optional `undo` (default false).
- `delete`: `id`, `version`; includes known children.
- `restore`: `id`, optional `list`; the saved destination is required when `list` is omitted.
- `image`: `id`, `imageID`; explicit byte read.

Container operations:

- `sections` listing: optional `list` ID or exact name, resolved in Core before a list-scoped native read.
- Creation: `name`; sections and templates also require `list`; lists allow `fields`; smart lists require `fields` with nonempty `filters`; templates allow `includeCompleted`.
- List edit: `id`, optional sparse `set`, optional `clear:["color","icon","group"]`; at least one change.
- Smart-list edit: `id`, optional sparse `set:{name,color,icon,match,filters}`, optional `clear:["color","icon"]`; at least one change.
- Group or tag edit: `id` or `tag`, respectively, and `set:{"name":"…"}`; tags use native label matching.
- Section edit: `id`, `list`, nonempty `set:{name?,position?}`; before/after position; no clear or null.
- Container delete or clear-completed: `id`, `confirmed:true`; tags use `tag` and sections also require `list`.
- Template use: `id`, optional `name` for the new list.
- Other listings, `catalog`, `doctor` and `deleted`: empty object.

Reminder creation takes top-level `title` and optional `list`; `fields` excludes both. Edit `set` accepts `title`, `list`, `notes`, `due`, `start`, `recurrence`, `earlyAlerts`, `location`, `contact`, `url`, `priority`, `flagged`, `urgent`, `completed`, `tags`, `parent`, `section`, `position` and `assignee`. References resolve in Core; `assignee` accepts `me` or a unique member. On creation, an omitted list inherits the parent's list or selects the unique default; on edit, omitting list preserves it. Reminder position uses before/after and a neighbor UUID. Read fields retain ID suffixes and position, which participates in versioning.

`clear` accepts `notes`, `due`, `start`, `recurrence`, `earlyAlerts`, `location`, `contact`, `url`, `priority`, `flagged`, `urgent`, `completed`, `tags`, `parent`, `section` and `assignee`. Optional values are removed; collections reset to empty, booleans to false and priority to none. No cascading clears occur. Omitted fields stay unchanged; false, empty strings and arrays are values subject to validation. Duplicate clears, set/clear conflicts, nulls, unknown fields and empty edits fail. List edits use sparse `set` and clear only color, icon or group. List and section neighbor references accept scoped ID/name resolution. Container edits are non-versioned local read/merge/save and may race. Reminder version checks are optimistic, not atomic CAS. The deletion journal does not guarantee indefinite recovery or container reconstruction.

Section edit uses `sections edit ID --list LIST --set-json JSON` on CLI and `sections_edit` on MCP. Name-only, order-only and combined changes share one sparse typed patch and one native update/save. Omitted attributes are not resent. Core resolves the target and optional neighbor in the required list context and rejects self, unknown or ambiguous references before mutation; empty sets, nulls and clear fields fail validation. There are no rename or move aliases.

Find query keys: `text`, `matching` (`exact`, `prefix`, `word`), `tags`, `excludeTags`, `tagMatch` (`all`, `any`), `list`, `smartList`, `includeCompleted`, `completed`, `flagged`, `urgent`, `repeating`, `hasLocation`, `hasDueDate`, `limit`, `offset`. Matching requires nonblank text and defaults to `word`; text uses native `textualField` criteria. Search `scope` is not exposed and is rejected. Tags and excludeTags are label arrays without `#`, whitespace or NUL; omitted/empty arrays add no filtering; included tags default to all-of; `tagMatch` requires nonempty included tags. Native hashtag include/exclude selection runs first. Default incomplete-only and explicit completed constraints remain native search criteria, not local filters. Unverified optional-date criterion encodings are not exposed.

For ordinary queries, explicit `completed:true/false` overrides `includeCompleted` and selects only completed or incomplete reminders; with `completed` omitted, `includeCompleted:true` selects all and false/default selects incomplete. Smart-list mode rejects `completed` and other criteria, but allows `includeCompleted`, `limit` and `offset`. Default limit is 100, offset 0. Criteria are matched and paged by native search in native order. Smart-list paging slices native IDs in returned order. Neither mode promises a stable snapshot across requests.

CLI `--query-json` is shorthand for the same top-level fields. Supplying a field in both JSON and a flag fails regardless of order. All fields have kebab-case flags; arrays use `--tags-json` and `--exclude-tags-json`, `--include-completed` is a switch, and other boolean filters take literal `true` or `false`.

List write fields: `name`, `color`, `icon`, `group`, `pinned`, `kind` (`standard/groceries`), `sort` (`manual/due/creation/priority/title`), `position`. List creation supplies name at top level and excludes it from `fields`; creation defaults are retained for omitted fields. List edits preserve omissions and use explicit clear; null is not a clearing instruction.

Smart-list add takes top-level `name` and required `fields:{filters,match?,color?,icon?}`, with `match` defaulting to `all`. Neither `id` nor `name` belongs in creation fields; `set` cannot contain `id`. Smart-list edits preserve omitted fields, replace supplied filters as a whole nonempty array, and clear appearance only explicitly. Empty edits, duplicate filter families, duplicate/conflicting clears, unknown fields and nulls refuse. Core resolves the target once and submitted list references, merges/validates state, then sends only intended native changes in one update/save. Name/appearance-only edits omit filterData; match/filter edits regenerate it from the merged supported definition. Lists containing unknown filters refuse even rename-only edits as deliberate safety policy. This is local read/merge/save, not CAS.

Images are `{fileName, contentType, bytes}` with base64 `bytes`; MCP never reads caller-supplied filesystem paths. CLI `--image` reads a bounded regular file in the frontend, converts it to exactly this payload and drops the original path. Runtime requests and results are capped at 16 MiB before MCP wrapping; JSON/base64 overhead reduces usable attachment bytes. Ordinary reads return image metadata only. Explicit image read reports `permission` (exit 3) when macOS denies Full Disk Access to the packaged app, or `notFound` (exit 2) when the attachment is not present locally, typically because iCloud has not downloaded it.

Examples of `tools/call` arguments:

```json
{"name":"add","arguments":{"title":"Buy fish","list":"Inbox","fields":{"due":{"kind":"date","value":{"year":2030,"month":2,"day":3}}}}}
{"name":"edit","arguments":{"id":"REMINDER_ID","version":"VERSION","set":{"flagged":false,"notes":""},"clear":["due"]}}
{"name":"sections_edit","arguments":{"id":"SECTION_ID","list":"LIST_ID","set":{"name":"Later","position":{"kind":"after","value":"OTHER_SECTION_ID"}}}}
{"name":"lists_edit","arguments":{"id":"LIST_ID","set":{"pinned":false},"clear":["icon","group"]}}
{"name":"find","arguments":{"text":"fish","tags":["work","home"],"excludeTags":["blocked"],"tagMatch":"any"}}
```

## Results, cancellation and uncertainty

Catalog listings read only the selected native family. `sections(list:)` resolves the list in Core; the facade never splits colon-delimited strings. Scope is validated against the worker's typed result, and the public result shapes are stable:

```json
{"kind":"catalog","catalog":{"lists":[],"groups":[],"sections":[],"tags":[],"smartLists":[],"templates":[]}}
{"kind":"lists","lists":[]}
{"kind":"groups","groups":[]}
{"kind":"sections","sections":[]}
{"kind":"tags","tags":[]}
{"kind":"smartLists","smartLists":[]}
{"kind":"templates","templates":[]}
```

`CallTool.Result.structuredContent` is the same stable envelope as CLI `--json`. A text content item contains the same JSON for clients without structured-content support. `isError` is true for both failed and unknown outcomes.

```json
{"status":"ok","result":{"kind":"reminders","reminders":[{"id":"R","fields":{"title":"T","listID":"L"},"images":[],"childIDs":[],"version":"TOKEN"}]},"warnings":[]}
{"status":"failed","error":{"code":"conflict","message":"Reminder changed","affectedIDs":[]},"warnings":[]}
{"status":"unknown","error":{"code":"outcomeUnknown","message":"Final answer unavailable","affectedIDs":["R"]},"warnings":["Inspect state before retrying."]}
```

Reminder rows also expose optional read-only `creationDate`, `lastModifiedDate` and `completionDate` as ISO-8601 UTC strings outside `fields`; missing values are omitted and these fields cannot be submitted. They are excluded from version hashing. Template entries retain optional read-only `color`/`icon`, normalized identically to list and smart-list appearance. Result kinds are `reminders`, `mutation`, `catalog`, `lists/groups/sections/tags/smartLists/templates`, `deleted`, `image`, `diagnostics`, `version` and CLI-only `help`. Mutations retain affected IDs, computed count, versioned reminders and lists. Deletion output has explicit `scope:"toolOnly"` and entries, not all-system Recently Deleted.

Swift task cancellation from the official SDK runs the facade's cancellation handler, including while queued. Active Runtime polling observes the token, stops/reaps the worker and drains pending pipe bytes so a just-written mutation marker cannot be lost. Pending canceled calls reach Runtime's pre-spawn check and cannot become delayed writes. EOF or signals cancel and drain active/queued calls before frontend exit. Per-worker deadlines are 30 seconds (explicit CLI `setup`: 120); queue wait does not extend the worker's own deadline.

A cancellation before possible mutation is a definite pre-mutation failure. After mutation, missing, malformed or contradictory output remains `unknown`, not definite failure. A clean authoritative final result can still win a cancellation race. The official SDK client intentionally cancels its waiter and ignores late responses after cancellation, so a client may never receive the final unknown envelope: cancellation is advisory, not rollback or proof of no save. Re-read state and affected IDs before retrying; never blindly retry creation or deletion. Local acceptance is not proof of iCloud delivery.

## SDK provenance

`Package.swift` pins the official SDK tag 0.12.1. The SDK owns initialize/version negotiation, framing, request handling and cancellation notifications. Its server stop does not itself reap application workers, so facade shutdown explicitly owns that responsibility.
