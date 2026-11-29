# Architecture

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

The [CLI](docs/cli.md) parses flat flags and batch objects into typed Core commands. It reads and bounds attachment inputs, writes `image --out` atomically, and renders human text or one JSON envelope. Help and version are answered locally without spawning a worker. Only the worker constructs the Native backend.

One transport request carries an ordered command array, or a setup/doctor request. The worker shares one backend and one `Operations` instance across the array. Multi-target operations and batches run sequentially, stop on the first failed or unknown item, and never roll back or retry previous saves. A per-item mutation flag distinguishes a later pre-save failure from uncertainty after that item crossed the mutation boundary. Committed receipts survive a partial stop.

## Runtime isolation

The frontend starts the same resolved executable with `responsibility_spawnattrs_setdisclaim`. The child handles one request, replies once, and exits. It has a new process group, reset signal dispositions, closed unrelated descriptors, and an environment stripped of `DYLD_*`. Missing or failed disclaim refuses to spawn; there is no caller-permission fallback.

The [Runtime](docs/runtime-api.md) transports opaque bytes in newline-delimited JSON: build-ID handshake, request, optional `mutationStarted` marker, final result. Each decoded payload can be up to 24 MiB, enough for a 16 MiB raw image encoded as base64 inside the typed payload. Diagnostics retain up to 64 KiB and go to stderr, not stdout.

Each operation's synchronous pre-save callback writes the channel's marker before entering the backend; subsequent callbacks are idempotent on the wire. A clean valid final frame remains authoritative after an abnormal worker exit. Missing replies after a marker and corrupt stdout after dispatch are unknown, not definite no-write failures. SIGINT/SIGTERM trigger cancellation, stopping and reaping the worker and draining pending pipe bytes. Cancellation is not rollback.

## Core and deletion journal

[Core](docs/core-api.md) owns typed values, validation, name and ID resolution, sparse changes, and synchronous operations. Its `Codable` values encode civil dates as ISO strings and use tagged objects for associated values such as smart filters and recurrence ends. The CLI reuses these models rather than mirroring them. Read-only timestamps are ISO-8601 UTC in CLI JSON.

Update, complete, and delete compare an optional user-supplied version token against the first read. All three recheck the read snapshot immediately before mutation, even if no token was supplied. This is optimistic read/check/save, not cross-device compare-and-swap.

Soft deletion persists intent at `~/Library/Application Support/RemindersCLI/deleted.json` under a cross-process lock before native mutation. `deleted` reconciles only the tool's recorded IDs and does not expose system-wide Recently Deleted. Restore uses the saved or explicit destination, verifies records and parent/child relationships by readback, and preserves evidence if confirmation fails. There is no permanent purge.

## Native and permissions

[Native](docs/native-api.md) translates Core values into calls through `ReminderKitShim`, which owns private selectors, ABI checks, and Objective-C exception handling. Reads use native by-ID lookup, title-equals lookup, criteria search, and tag selection. Unsupported capabilities fail explicitly. Ordered section creation and sparse section edits share the same ordering helper; the creation or edit and order are submitted in one `REMSaveRequest`.

Saves use request-owned receipts and report uncertain outcomes with known affected IDs. A recurring completion requires evidence of a newly introduced request-owned completed copy. Restoration can need a separate relationship repair save; local acceptance never proves remote iCloud delivery.

Only explicit `reminder setup` requests full Reminders access. `doctor` never prompts and probes only with prior authorization. Ordinary reads use attachment metadata; only explicit byte reads may require Full Disk Access for `Reminder.app`. The worker receives image bytes, not frontend paths, and retains staged files when native consumption is uncertain.

## Packaging and verification

The [build](docs/install.md) produces `dist/Reminder.app` and an adjacent exec wrapper. It does not install the app or modify TCC settings. Automated builds use ad-hoc signing; rebuilds can invalidate consent. An optional local signing identity is supported for separately configured builds.

Offline tests use fixtures and real one-shot subprocesses without opening a real Reminders store, requesting permission, or modifying user data. They cover ordering and mutation receipts, per-item batch failures, process cleanup, and a 16 MiB image round trip. Native metadata and offline fixtures do not certify live account behavior. Live smoke is separately opt-in and touches only run-owned fixtures.
