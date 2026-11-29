# One-shot Runtime API · v0.5.0

`ReminderRuntime` imports only Foundation and RuntimeShim. It knows no Core command, result, error, or permission type. `ReminderCLI` owns serialization, `--worker` dispatch, packaging, and translating the opaque result into user output. Swift 6.2+, macOS 26+, Apple silicon. No third-party packages, daemon, network service, or retry.

## Frontend

```swift
public struct RuntimeClient: Sendable {
    public init(executable: URL? = nil, arguments: [String] = ["--worker"])
    public func execute(
        request: Data,
        buildID: String,
        deadline: TimeInterval = RuntimeLimits.defaultDeadline,
        cancellation: RuntimeCancellation? = nil
    ) -> RuntimeReply
}

public final class RuntimeCancellation: @unchecked Sendable {
    public init()
    public func cancel()
    public var isCancelled: Bool { get }
}
```

`execute` is synchronous; `deadline` is a positive finite duration in seconds, measured with monotonic uptime from call entry, not an absolute Date. Default is 30 seconds; setup should pass `RuntimeLimits.setupDeadline` (120 seconds). The duration includes handshake, request IO, response IO and worker exit. Cancellation or deadline terminates the process group with SIGTERM, allows 100 ms if the leader is still running, then SIGKILLs and reaps the direct child. An already exited leader triggers immediate group cleanup and bounded pipe draining; descendants holding inherited pipes cannot delay completion until the request deadline. Poll responsiveness is at most 20 ms plus bounded frame processing and cleanup; this is not a hard real-time guarantee. Even successful calls reap the worker before returning. The caller must not independently waitpid or reap Runtime's children.

Nil executable resolves the current executable using the OS, then canonicalizes symlinks; it does not trust argv[0], PATH or the current directory. An injected absolute file URL or argument array is useful for fixtures and other composition; it never relaxes disclaimed spawn. Production CLI uses the defaults. No request bytes are sent until a matching hello has been fully validated. Request stdin is closed after exactly one line. There is no automatic retry of any operation.

`buildID` is injected by CLI or packaging into both the frontend call and worker initializer: nonempty, at most 128 UTF-8 bytes, no NUL, compared exactly. Runtime does not generate it or inspect Info.plist. Equality compares UTF-8 bytes, not Swift's canonically equivalent Unicode strings. A signed app can supply its unique `ReminderBuildID` plist key; a development executable can supply a deterministic development ID. This detects version mixups; it is not cryptographic authentication.

```swift
public struct RuntimeReply: Sendable {
    public enum Outcome: Equatable, Sendable {
        case result(Data)
        case failed(RuntimeIssue)
        case outcomeUnknown(RuntimeIssue)
    }
    public let outcome: Outcome
    public let diagnostics: Data
    public let diagnosticsTruncated: Bool
    public let mutationStarted: Bool
    public let issue: RuntimeIssue?
    public let exitStatus: Int32?
    public let processID: Int32?
    public let waitedForTerminationGrace: Bool
}
```

`mutationStarted` records whether the pre-save marker was observed, including on `.result`. It must survive CLI result decoding: if a typed payload cannot be decoded or validated with this flag true, CLI must report `outcomeUnknown`, not a definite no-write failure. A valid batch reply also records per-item mutation flags: an early committed item can explain the channel marker while a later item failed before mutation. A Runtime `.result` is an authoritative opaque worker reply, not a claim that Core succeeded. Core may encode failure, partial evidence or unknown. No final result with a clean stream and no mutation marker is a definite transport failure; after mutation, a missing result, crash, timeout, cancellation or IO failure is unknown. Corrupt stdout after request dispatch is also conservatively unknown even if `mutationStarted` is false, because corrupted output can hide a marker. Pre-dispatch protocol or build failures are definite and send no request. Never retry an unknown write automatically.

`waitedForTerminationGrace` is true when the stop path entered the 100 ms termination grace before the leader exited; it is false when the leader had already exited. It is diagnostic only and does not change outcome classification.

A normal successful exchange has nil `issue` and exitStatus 0. One valid final frame followed by clean stdout is authoritative even if the worker later exits nonzero, is signalled, or has to be stopped at deadline or cancellation: outcome stays `.result`, with `.workerExited`, `.deadline` or `.cancelled` in `issue`. Exit status is the exit code or 128+signal. Duplicate results, contradictory or out-of-order frames, malformed frames or partial trailing stdout invalidate the stream and discard the result; no status-ok is returned. After dispatch this is unknown, with or without an observed mutation marker. Stderr never invalidates a valid result. Cleanup drains committed stdout after stopping the worker, including queued mutation markers, before classifying timeout or cancellation.

Diagnostics are arbitrary bytes, not guaranteed UTF-8. A refusal before spawn has nil processID and exitStatus; spawned process IDs identify already-reaped children.

`RuntimeIssue` cases are `invalidConfiguration`, `oversizedPayload`, `spawnRefused(code: Int32, disclaim: Bool)`, `buildMismatch`, `invalidFrame`, `unexpectedFrame`, `truncatedOutput`, `io(code: Int32)`, `deadline`, `cancelled` and `workerExited`. They are transport issues, not Core error codes. The disclaim flag distinguishes missing or failing responsibility SPI from other spawn failures.

## Worker

```swift
public final class WorkerChannel: @unchecked Sendable {
    public init(buildID: String, input: Int32 = 0, output: Int32 = 1) throws
    public func readRequest() throws -> Data
    public func mutationStarted() throws
    public func finish(result: Data) throws
}
```

The initializer writes hello immediately, before reading any request. Descriptors are borrowed, not closed by the channel; production uses stdin/stdout. Read one request, decode the CLI's `WorkerRequest`, execute it, encode the typed `WorkerResponse`, finish, and exit. An operations request carries an ordered array of Core commands; `WorkerComposition` runs it sequentially on one native backend and stops at the first failure or unknown outcome. The frontend decodes and parses [batch input](cli.md#batches-and-partial-results) before dispatch; those raw JSON objects do not travel on the wire. The typed payload uses Core's composed values (for example, `Reminder.fields` and `ReminderList.fields`); the outer Runtime frame format is unchanged. Only after decoding the typed response does CLI presentation flatten rows and map failures to public exit statuses. `RuntimeReply.exitStatus` is the worker process exit status, not that public mapping. `readRequest` requires EOF after the single request line and rejects extra requests or trailing bytes. Do not instantiate native stores or request authorization before handshake and request validation.

Pass `try channel.mutationStarted()` as the synchronous Core pre-save callback. The marker is fully written before this call returns. If it throws, abort the save; swallowing this error violates the no-false-failure guarantee. Repeated pre-save callbacks on the same channel are idempotent. `finish` is permitted once, after reading a request, with or without mutation. Re-reading, finishing twice, or mutation after finish throws. A read, write or oversize-result failure poisons the channel. Exit on errors; never improvise another stdout protocol or retry a save. There is only one transport request, even when it contains multiple commands. The worker does not read another request.

All channel calls serialize through a lock; do not invoke the callback reentrantly while another channel call is active. Read and write are intentionally blocking on the worker; the frontend's bounded transport and termination policy supervise them. Use stderr exclusively for native diagnostics, never print to stdout.

## Signal and cancellation integration

CLI installs cancellation handling before executing. A DispatchSource signal handler on a nonblocked queue calls `token.cancel()`; the signal's default immediate termination is ignored while the source is installed. Do not call the lock-taking token API inside an async POSIX signal handler, and do not exit the frontend until `execute` has returned and reaped the worker. Swift Task cancellation is not implicitly wired to this synchronous API; SIGINT/SIGTERM integration is CLI-owned. An uncatchable frontend SIGKILL or host crash cannot run cleanup; Runtime does not claim to prevent that orphan case.

## Wire and bounds

UTF-8 newline-delimited JSON; field sets below are exact. No blank lines, unknown fields or types, duplicate keys or frames, extra requests, or frames out of order:

```json
{"type":"hello","buildID":"package-build-id"}
{"type":"request","payload":"base64 opaque request"}
{"type":"mutationStarted"}
{"type":"result","payload":"base64 opaque result"}
```

Hello, result and marker are worker stdout; request is frontend stdin. The marker is optional for reads and appears at most once before result. Decoded request and result are limited to 24 MiB each. The outer base64 length cap is `4 * ceil(24 MiB / 3)`; the entire line cap excluding newline is that value plus 1024 bytes (`RuntimeLimits.frameBytes`). A raw 16 MiB image becomes about 21.34 MiB of base64 inside the CLI's typed JSON payload. Neither JSON layer escapes slashes, so even slash-heavy image bytes fit when the complete payload is within the cap. Diagnostics retain the first 64 KiB, flag truncation, and drain the rest. Stdout, stderr and request writes are multiplexed concurrently with nonblocking parent descriptors and bounded chunks; the line accumulator is capped. A worker that fills stderr before hello, or while the parent writes a maximum-sized request, cannot deadlock the pipes. The frontend stops on protocol violations.

## Isolation

RuntimeShim alone resolves the private `responsibility_spawnattrs_setdisclaim` and `sandbox_check` symbols. Missing or failed disclaim refuses to spawn; there is no caller-responsibility fallback, including for injected fixtures. Spawn uses closed-by-default descriptor inheritance, explicit stdin/stdout/stderr pipes, a new process group, reset cancellation-signal dispositions and mask, and an environment stripped of all `DYLD_*` entries. Parent pipe writes suppress SIGPIPE per descriptor, not through process-global handlers. The group is stopped on all return paths, including leftover cooperative worker descendants. Runtime is not a sandbox against hostile same-user processes that escape groups or spoof executables or protocols.

`SandboxState.current` returns `.sandboxed`, `.notSandboxed` or `.unknown`. This is best-effort process sandbox detection only. It neither requests nor infers Reminders authorization. Successful fixture spawn does not verify TCC responsibility attribution, signed-app identity, entitlements, iCloud delivery or live ReminderKit behavior. Those require separately authorized observation. No live reminders, permission prompts, installation, signing changes or reference-repository modifications are part of Runtime tests.

## Verification

`bash scripts/test.sh --filter ReminderRuntimeTests` is the test command. Tests compile an independent fixture executable from the same Runtime and shim sources, import the public Runtime module, and inject its executable and arguments into the production client. There is no test-only transport or disclaim bypass. Fixture artifacts are private temporary files; children are checked for reaping, including failures. These tests never verify live permissions or TCC attribution.
