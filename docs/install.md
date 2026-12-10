# Installation and setup · v0.5.2

`reminder` requires Apple silicon and macOS 26 or later. Private ReminderKit behavior can change between macOS versions. Prebuilt Homebrew binaries use ad-hoc signing and are not Developer ID signed or notarized.

## Homebrew (prebuilt)

```sh
brew install astrosheep-zero/tap/reminder
reminder --version
reminder --help
reminder add --help --json
reminder doctor --json
reminder setup
```

The Homebrew formula installs a prebuilt arm64 `RemindersBridge.app` into its `libexec` directory and a `bin/reminder` exec wrapper that keeps the executable inside its bundle. No Swift toolchain, Xcode or Command Line Tools are required.

Installation does not launch the app, request Reminders access or change keychains. The first Reminders command asks macOS for access and waits up to 25s for the dialog; `reminder setup` does the same with a longer wait. `reminder doctor` never prompts. macOS may require you to approve the app under System Settings > Privacy & Security the first time it runs. An ad-hoc signature has an unstable code identity across upgrades, so a later version may require running `reminder setup` again.

`reminder --version` reports the installed version; check for `0.5.2` when using this guide. `--version --json` adds the build ID. `reminder --help` lists commands; `reminder <cmd> --help` shows syntax and examples. See the [CLI reference](cli.md) for flat JSON records and flags. When upgrading scripts, read reminder and list properties directly from each record.

## Build from source

```sh
git clone https://github.com/astrosheep-zero/reminders-cli.git
cd reminders-cli
bash scripts/test.sh
SIGNING_IDENTITY="-" bash scripts/build-app.sh
./dist/reminder --version
./dist/reminder doctor --json
./dist/reminder setup
```

Source builds require a Swift 6.2 or later toolchain (Xcode or Command Line Tools). There are no external package dependencies. `scripts/build-app.sh` creates `dist/RemindersBridge.app` and the adjacent `dist/reminder` exec wrapper. It does not install into Applications or PATH, change keychains or TCC settings, launch the app or request permission.

To produce a release tarball instead of only local output:

```sh
SIGNING_IDENTITY="-" bash scripts/build-app.sh --archive /tmp/reminder.tar.gz
```

The archive contains `RemindersBridge.app` and the `reminder` wrapper with extended-attribute clutter suppressed, suitable for a Homebrew formula.

The bundle identifier is `dev.astrosheep.reminders-bridge`. Automated builds must pass `SIGNING_IDENTITY="-"` explicitly to guarantee ad-hoc signing even if a local identity is configured. For a separately authorized manual build with an existing identity, either pass its fingerprint explicitly:

```sh
SIGNING_IDENTITY='YOUR_EXISTING_CERTIFICATE_FINGERPRINT' bash scripts/build-app.sh
```

or place its exact 40-hex SHA-1 certificate fingerprint in `~/.config/reminders-cli/signing-identity`. An explicit environment variable takes precedence. An invalid configured fingerprint or unavailable identity fails the build rather than silently falling back to ad-hoc signing. A stable signer and designated requirement can retain TCC consent across updates, but that must be verified on the host; the certificate name alone is not an identity.

Keep `dist/reminder` beside `dist/RemindersBridge.app`. `swift run` is a development build with a deterministic development handshake ID, not a stable signing identity for permissions.

## Current limitations

Explicit image-byte reads (`reminder image`) are attributed to the packaged `RemindersBridge.app`, not to your terminal, because the isolated worker disclaims caller TCC responsibility. Without Full Disk Access for `RemindersBridge.app`, macOS denies the read and the command reports `permission` (exit 3). Grant Full Disk Access to `RemindersBridge.app` in System Settings > Privacy & Security > Full Disk Access, then retry:

```sh
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
```

Ordinary reminder reads and image add/remove do not use this path. If an attachment is missing or not downloaded from iCloud, the command reports `notFound` (exit 2); download it in Reminders and retry. Cross-device iCloud delivery is not verified.
