# Capabilities and known limitations · v0.5.0

This is a feature reference, not a certification of native or account-specific behavior. Private ReminderKit capabilities can change between macOS versions and accounts.

## Supported feature families

All families below are exposed by the [CLI](cli.md). `setup` is the only command that can prompt for access.

- Reminders: find, show, create, multi-target edit, complete and uncomplete, soft delete, restore. Ordinary find supports native text/list/status/tag criteria plus exact priority, civil due day/local time/range, today, overdue, section, shared-assignee, and parent/child hierarchy filters before pagination, and deterministic pre-pagination sorting by due, start, priority, creation, modified, completion or title. Edit adds or removes individual tags without replacing the set, and dependent recurrence/alerts/urgency follow a cleared due unless explicitly set. Smart-list search is a separate mode that also accepts sorting. Show and update use direct by-ID lookup and native title-equals resolution; `show --subtasks` appends active subtasks without duplicate rows. Ambiguous names refuse.
- Reminder fields: title, notes, URL, priority, flagged, urgent, completion, incremental tag add/remove, due/start, early alerts, recurrence, location and vehicle triggers, contact triggers, parent/section/position, shared-list assignment and image metadata.
- Lists: enumeration with default marker and joined members, create, sparse edit, delete, clear-completed, appearance, grouping, pin, grocery kind, sort family with direction, and ordering.
- Groups: enumerate, add, `edit --name`, delete. Nonempty group deletion refuses.
- Sections: list-scoped listing, add, sparse name/order edit, delete. `sections add --before|--after` creates and orders in one native save. A neighbor must belong to the same list.
- Tags: counts, enumeration, name change/merge via `edit --name`, remove. Tag reads count native-selected IDs; mutations use native label identities and verify receipt membership.
- Smart lists: native CRUD and content evaluation, with flat flags for tag/date/priority/flagged/list/location filters. Edits replace or clear individual families and must retain at least one filter.
- Templates: native list/save, create with optional completed items, instantiate with an optional new-list name, and delete.
- Soft deletion and recovery: journaled intent before save, known root/children and saved parent evidence, strict restore readback. Scope is `toolOnly`, never all-system Recently Deleted. No permanent purge.
- Diagnostics: `doctor` inspects bundle metadata and the static signature without prompting; the sentinel read runs only when full access is already granted.

The CLI projects typed results into JSON with a `kind` discriminator, flat reminder/list records, and civil ISO date strings. Core owns the reusable field values and validation; Native owns search execution, including pre-pagination matching of exact priority, civil due, section, assignment and hierarchy filters and pre-pagination sorting. CLI presentation adds version and mutation count to the public records and maps failure codes to exit statuses. Text reads include details below each reminder summary. Sparse edits distinguish absent, set, and explicit clear. `--expect-version` is optional for single-target reminder mutations; the final optimistic snapshot recheck is not an atomic cross-device compare-and-swap. Multi-target commands and `batch` share one worker and stop at the first failed or unknown item without rolling back earlier saves.

## Intentional refusals and unsupported native shapes

A missing selector or account capability fails `unsupported` explicitly; it never becomes fabricated empty success. Pre-save refusal is definite. Anything uncertain after the mutation boundary is `outcomeUnknown` with known affected IDs and journal evidence retained.

- Arbitrary smart-list time windows, overdue-only smart filters and coordinate-free place filters are not writable.
- Smart-list date ranges support civil `[from,before)` days and one-direction relative hours/days/weeks/months. Zero, bidirectional, negative and minute ranges refuse. Smart-list priorities exclude `none`; ordinary find permits it.
- Multiple recurrence rules, weeks-of-year/days-of-year/setPositions, multiple URL attachments and multiple location/vehicle triggers cannot be represented losslessly; reading such a reminder fails `unsupported`.
- Unrecognized future native list sorting styles fail `unsupported`; all ten currently exported styles map to a sort family plus direction.
- Reminder `clear(position)` is unsupported. List and section `position` are write-only ordering directives; omission means no reordering, and `--first`/`--last` resolve to a concrete edge anchor.
- A smart list containing unknown native filters is preserved on read. Name/color/icon-only edits and appearance clears preserve those opaque filters; changing `match` or any filter family refuses as deliberate safety policy.
- Cross-list parenting, nesting deeper than one level, self-parenting, and invalid section or neighbor references refuse. A parent with subtasks moves across lists with its subtree in one save. Subtasks cannot also belong to a section.
- Deleting a nonempty group refuses. Deleting a section retains its reminders.
- No invitations, permanent purge, broad cleanup, account selection, or generic native RPC is exposed.
- Ordinary search does not expose scope or creation/modification/completion date range predicates; it can sort by creation, modification or completion date, and missing dates sort last. Civil due filters, `--today` and `--overdue` use local calendar values; time-zone suffixes are not accepted.

## Images and permissions

Ordinary reminder reads and image removal use attachment metadata only, including attachments not yet downloaded from iCloud (their `fileName` is synthesized and `sourceURL` omitted). `add`/`edit --image` supply up to 16 MiB of raw input bytes through the 24 MiB worker payload. Only explicit `reminder image` reads existing attachment bytes, and it reads exactly the requested attachment; `--out <path>` writes them atomically.

The isolated worker disclaims the caller's TCC responsibility, so an explicit byte read is attributed to the packaged `Reminder.app`. Without Full Disk Access for that app, macOS returns `NSCocoaErrorDomain/257` and the command reports `permission` (exit 3). Grant Full Disk Access to `Reminder.app` under System Settings > Privacy & Security > Full Disk Access, then retry:

```sh
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
```

An attachment that is missing or not downloaded from iCloud reports `notFound` (exit 2) and should be downloaded in Reminders first; Full Disk Access does not fix that case. Other read errors report `backend` (exit 6) with the underlying diagnostic. Normal reminder operations never require Full Disk Access, Automation, Accessibility, Contacts or Location access, and never prompt.

## Local save versus iCloud

A successful save means local-system acceptance on this Mac. It is not independent proof that another device received the change through iCloud. Cross-device delivery and second-device observation remain unverified. Container edits are local read/merge/save and can race a concurrent device even when reminder version checks are in use.

## Evidence status

Offline tests cover flat records and typed CLI parsing, civil date/priority pagination, sparse filter edits, Core validation and journals, native translation and ABI preflight, single-save section ordering, worker isolation and cancellation, per-item batch receipts, and a 16 MiB image round trip. They never request permission, open a real Reminders store, or modify user data. Earlier signed builds were exercised against live data; those results do not certify v0.5.0.

`scripts/live-smoke` is syntax-checked only for this release and is not executed by verification. A live run requires already granted access and fresh explicit opt-in (`REMINDER_LIVE_SMOKE=I_UNDERSTAND_THIS_WRITES_TEST_DATA`). It creates run-owned fixtures, verifies exact IDs, and stops without cleanup on failure or uncertainty. Its receipts may be needed to inspect remaining fixtures.
