# Architecture

`reminder` is one executable with three modes: the CLI frontend, the long-lived MCP stdio frontend, and an internal one-shot `--worker` backend. Both public frontends use the same facade registry, schemas, typed dispatch and output mapping. MCP never shells out to CLI commands.

```text
ReminderCLI   ReminderMCP        public frontends
      \          /
       ReminderFacade            registry, schemas, validation, dispatch, output
             |
       ReminderRuntime           bounded opaque-byte transport
             |
        RuntimeShim              responsibility and sandbox SPI
             |
       ReminderCore              typed values, operations, validation, journal
             |
       ReminderNative            ReminderKit translation
             |
      ReminderKitShim            Objective-C private-API boundary
```

## Frontends and facade

`ReminderCLI` owns argument parsing, image-file input, human text and help rendering. `ReminderMCP` uses the official `modelcontextprotocol/swift-sdk` and exposes the same operations as tools. `reminder --version [--json]` and both help tiers are answered locally without spawning a worker.

`FacadeOperations.definitions` is the single registry for operation names, positional arguments, CLI option adaptation, summaries, input schemas and typed dispatch. `inputSchema` is generated from that registry, which is also used to validate and convert invocation arguments. A subcommand `--help [--json]` therefore reports the exact schema the command accepts. Unknown operations, unknown or nested fields, wrong primitive types, nulls, missing arguments and false required confirmations refuse before any worker dispatch.

`WorkerComposition` is the worker-side boundary; it composes typed Core operations with the injected backend. Production injects Native only inside the internal worker branch. Core has no dependency on the SDK, and Runtime has no dependency on Core.

## Runtime isolation

The frontend encodes one typed request and starts the same resolved executable as a worker with `responsibility_spawnattrs_setdisclaim`. Each worker handles exactly one request, replies once and exits. It runs with closed unrelated descriptors, a new process group, reset signal dispositions and an environment stripped of `DYLD_*`. If the disclaim SPI is missing or fails, the spawn is refused; there is no caller-permission fallback.

Transport is newline-delimited JSON over stdin/stdout: a build-ID handshake, an opaque request, an optional `mutationStarted` marker and a final result. Request and result are capped at 16 MiB; diagnostics retain 64 KiB. Handshake, frame ordering, duplicate frames and trailing bytes are validated strictly. Worker diagnostics go to stderr, never stdout.

Core's synchronous pre-save callback writes `mutationStarted` before entering any mutating backend method. A clean valid final frame is authoritative even if the worker later exits abnormally. A missing, malformed, truncated or contradictory final answer after dispatch is conservatively `outcomeUnknown`; corrupted output may hide a marker, so an unobserved marker is not proof that no save occurred. There is no automatic retry of writes.

SIGINT and SIGTERM cancel through a dispatch token, stop and reap the worker, and drain pending pipe bytes. Cancellation is advisory, never rollback: a save that may have reached the store stays unknown.

## Core

Core defines `Codable`, `Sendable` value models, the `Command` enum, `Result`/`Failure` types and the `ReminderBackend` protocol. Operations execute synchronously and serially per instance. Core owns:

- Name and ID resolution, with exact container/member names and case-insensitive UUIDs.
- Sparse edit semantics: absent versus set versus explicit clear.
- Civil date and local date-time preservation, recurrence and alert validation.
- Version tokens: a deterministic hash of canonical visible mutable state, excluding read-only timestamps and image bytes. Comparison is optimistic read/check/save, rechecked immediately before mutation, not an atomic cross-device CAS.
- Delete, clear-completed and restore coordination.

A failed save is never invented as success. Errors use stable codes rather than localized strings: `invalidInput`, `notFound`, `ambiguous`, `conflict`, `permission`, `sandbox`, `unsupported`, `outcomeUnknown`, `backend`, `io`, `internal`.

## Deletion journal

Soft deletion writes `~/Library/Application Support/RemindersCLI/deleted.json` with a sibling cross-process lock, atomic replacement and restrictive permissions. Intent is persisted before native deletion; a journal failure aborts before the backend is called. Entries carry the original ID, title, list, parent, time and pending/confirmed state.

`deleted` reconciles saved IDs against native state outside the journal lock and merges only unchanged entries. It reports `scope:"toolOnly"`, never all-system Recently Deleted. Restore uses the saved destination or an explicit list, restores known children with their root, and verifies every restored record and relationship by readback. Uncertainty preserves evidence instead of deleting it. There is no permanent purge.

## Native

`ReminderKitShim` contains every private class, selector, typed `objc_msgSend` cast, private payload and Objective-C exception boundary. `ReminderNative` translates bridge payloads and Core values; it never exposes framework objects to Core or the frontends. Native reads use direct by-ID lookup, native criteria search, native title-equals resolution and native tag selection. Unsupported native shapes fail explicitly.

Saves use one request and one synchronous save per operation. Tracking receipts are limited to change items owned by that save. A recurring completion additionally requires a newly introduced request-owned completed copy. Native validation refusal before save is a definite failure; anything uncertain after the save boundary is `outcomeUnknown` with known affected IDs retained. Local save acceptance is not proof of iCloud delivery.

Image input is supplied as validated bytes; the worker stages private files and cleans them up only after a distinct newly added attachment ID is confirmed. Ordinary reads use image metadata only. Explicit byte reads are classified at the native file boundary as `permission` (exit 3) when macOS denies Full Disk Access to the packaged app, or `notFound` (exit 2) when an iCloud attachment is not present locally.

## Permissions and packaging

Only Reminders full access is requested, and only by the explicit `reminder setup` command. `doctor` and ordinary commands diagnose without prompting. No Full Disk Access, Automation, Accessibility, Contacts or Location access is requested for normal operation.

The build produces a minimal `Reminder.app` containing the executable and an adjacent exec wrapper, not a symlink. `scripts/build-app.sh` signs local output, optionally with a configured signing identity; ad-hoc signing has an unstable identity across rebuilds and may invalidate TCC consent. The script never installs into Applications or PATH, changes keychains or TCC settings, launches the app, or runs setup. `--archive <path.tar.gz>` writes a deterministic release tarball for Homebrew packaging.

The MCP frontend ignores SIGPIPE so a closed client pipe becomes EPIPE, allowing queued calls to drain and active workers to be reaped.

## Verification model

Offline tests use fixtures, the official SDK client/server and injected one-shot subprocesses. They never request permission, open a real Reminders store or modify user data. Private-API compatibility is checked through closed capability metadata before mutation, but metadata cannot prove live account behavior. Live smoke testing is explicit opt-in and restricted to fixtures created by that run.
