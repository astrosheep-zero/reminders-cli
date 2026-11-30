# Architecture · v0.5.0

`reminder` is a macOS CLI with no external package dependencies. The same executable runs as the public frontend or as an internal one-shot `--worker`. Parsing, typed dispatch, worker composition, and output presentation live together in `ReminderCLI`.

```text
ReminderCLI frontend ── ReminderRuntime / RuntimeShim ── same executable, --worker
                                                                │
                                                        WorkerComposition
                                                                │
                                                          ReminderCore
                                                                │
                                                          ReminderNative
                                                                │
                                                          ReminderKitShim
```

## CLI and worker

The [CLI](docs/cli.md) parses flat flags and decodes flat batch objects as Swift `BatchValue`s. Both use the same argument accessors and produce typed Core commands. CLI `groups/tags edit ... --name` maps to domain `.rename`; smart-list filters are ordinary flags, and explicit clears target individual properties or filter families. The frontend reads and bounds attachment inputs, writes `image --out` atomically, and owns text rendering, POSIX exit status mapping and public JSON. Its presentation rows flatten `ReminderFields` and `ListFields` without duplicating them, and add reminder `version` and mutation `count` to the envelope. Read-only timestamps are ISO-8601 UTC in CLI JSON. Help and version are answered locally without spawning a worker. Only the worker constructs the Native backend.

One transport request carries an ordered command array, or a setup/doctor request. The worker shares one backend and one `Operations` instance across the array. Multi-target operations and batches run sequentially, stop on the first failed or unknown item, and never roll back or retry previous saves. A per-item mutation flag distinguishes a later pre-save failure from uncertainty after that item crossed the mutation boundary. Committed receipts survive a partial stop.

## Runtime isolation

The frontend starts the same resolved executable with `responsibility_spawnattrs_setdisclaim`. The child handles one request, replies once, and exits. It has a new process group, reset signal dispositions, closed unrelated descriptors, and an environment stripped of `DYLD_*`. Missing or failed disclaim refuses to spawn; there is no caller-permission fallback.

The [Runtime](docs/runtime-api.md) transports opaque bytes in newline-delimited JSON: build-ID handshake, request, optional `mutationStarted` marker, final result. Each decoded payload can be up to 24 MiB, enough for a 16 MiB raw image encoded as base64 inside the typed payload. Diagnostics retain up to 64 KiB and go to stderr, not stdout.

Each operation's synchronous pre-save callback writes the channel's marker before entering the backend; subsequent callbacks are idempotent on the wire. A clean valid final frame remains authoritative after an abnormal worker exit. Missing replies after a marker and corrupt stdout after dispatch are unknown, not definite no-write failures. SIGINT/SIGTERM trigger cancellation, stopping and reaping the worker and draining pending pipe bytes. Cancellation is not rollback.

## Core and deletion journal

[Core](docs/core-api.md) owns typed domain values, validation, name and ID resolution, sparse changes, and synchronous operations. `Reminder` and `ReminderDraft` compose `ReminderFields` (including `alerts`); `ReminderList` composes `ListFields`. Their synthesized encoding is the typed worker shape, not the CLI presentation shape. `SmartFilter.Family` identifies a modeled filter independently of `SmartListClear`, which also covers appearance. Civil dates encode as ISO strings, and associated values such as smart filters and recurrence ends use tagged objects.

Update, complete, and delete compare an optional user-supplied version token against the first read. All three recheck the read snapshot immediately before mutation, even if no token was supplied; a cross-list parent move snapshots and rechecks the subtasks too. This is optimistic read/check/save, not cross-device compare-and-swap. Moving a reminder to another container drops the omitted address fields and the old ordering neighbor, so a move never replays a stale `--before`/`--after` anchor. `find` resolves section, member and parent references in Core, pushes their list scope down, and leaves filtering and pre-pagination sorting to Native; a plain search still reads no catalog. `show --subtasks` expands child IDs by direct lookup, and the CLI deduplicates merged rows by case-insensitive ID.

Soft deletion persists intent at `~/Library/Application Support/RemindersCLI/deleted.json` under a cross-process lock before native mutation. `deleted` reconciles only the tool's recorded IDs and does not expose system-wide Recently Deleted. Restore uses the saved or explicit destination, verifies records and parent/child relationships by readback, and preserves evidence if confirmation fails. There is no permanent purge.

## Native and permissions

[Native](docs/native-api.md) translates Core values into calls through `ReminderKitShim`, which owns private selectors, ABI checks, and Objective-C exception handling. Reads use native by-ID lookup, title-equals lookup, criteria search, and tag selection. Ordinary searches page natively unless exact priority, civil due, section, assignment, hierarchy matching or sorting is requested; Native owns the `REMSiriSearch` fallback, filters the ordered candidates, sorts stably before applying offset and limit, and keeps missing dates last even under `--reverse`. Unsupported capabilities fail explicitly. Ordered section creation and sparse section edits share the same ordering helper; the creation or edit and order are submitted in one `REMSaveRequest`. `--first`/`--last` resolve in Core to a concrete anchor for lists and sections, and in the bridge to an edge scan against the native manual order for reminders. A cross-list parent move applies the parent and each subtask inside one `REMSaveRequest` and confirms the relationships on readback.

Saves use request-owned receipts and report uncertain outcomes with known affected IDs. A recurring completion requires evidence of a newly introduced request-owned completed copy. Restoration can need a separate relationship repair save; local acceptance never proves remote iCloud delivery.

Only explicit `reminder setup` requests full Reminders access. `doctor` never prompts and probes only with prior authorization. Ordinary reads use attachment metadata; only explicit byte reads may require Full Disk Access for `Reminder.app`. The worker receives image bytes, not frontend paths, and retains staged files when native consumption is uncertain.

## Packaging and verification

The [build](docs/install.md) produces `dist/Reminder.app` and an adjacent exec wrapper. It does not install the app or modify TCC settings. Automated builds use ad-hoc signing; rebuilds can invalidate consent. An optional local signing identity is supported for separately configured builds.

Offline tests use fixtures and real one-shot subprocesses without opening a real Reminders store, requesting permission, or modifying user data. They cover flat records, typed CLI parsing, post-filter pagination, sparse updates, mutation receipts, per-item batch failures, process cleanup, and a 16 MiB image round trip. Native metadata and offline fixtures do not certify live account behavior. The live smoke script is separately opt-in and touches only run-owned fixtures; release verification does not execute it.
