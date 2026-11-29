# Installation and MCP setup

`reminder` requires Apple silicon and macOS 26 or later. Private ReminderKit behavior can change between macOS versions. Mirror builds use ad-hoc signing and are not Developer ID signed or notarized.

## Homebrew (prebuilt)

```sh
brew install astrosheep-zero/tap/reminder
reminder --version
reminder --help
reminder add --help --json
reminder doctor --json
reminder setup
```

The Homebrew formula installs a prebuilt arm64 `Reminder.app` into its `libexec` directory and a `bin/reminder` exec wrapper that keeps the executable inside its bundle. No Swift toolchain, Xcode or Command Line Tools are required.

Installation does not launch the app, request Reminders access or change keychains. Run `reminder setup` yourself to request full Reminders access; normal commands refuse when access is missing. macOS may require you to approve the unsigned app under System Settings > Privacy & Security the first time it runs. An ad-hoc signature has an unstable code identity across upgrades, so a later version may require running `reminder setup` again.

`reminder --version` reports the installed version. `--version --json` adds the build ID. `reminder --help` lists commands and global options; `reminder <cmd> --help [--json]` reports that command's exact CLI options and input JSON schema.

## Build from source

```sh
git clone https://github.com/astrosheep-zero/reminders-cli.git
cd reminders-cli
bash scripts/test.sh
bash scripts/build-app.sh
./dist/reminder --version
./dist/reminder doctor --json
./dist/reminder setup
```

Source builds require a Swift 6.2 or later toolchain (Xcode or Command Line Tools). `scripts/build-app.sh` creates `dist/Reminder.app` and the adjacent `dist/reminder` exec wrapper. It does not install into Applications or PATH, change keychains or TCC settings, launch the app or request permission.

To produce a release tarball instead of only local output:

```sh
bash scripts/build-app.sh --archive /tmp/reminder.tar.gz
```

The archive contains `Reminder.app` and the `reminder` wrapper with extended-attribute clutter suppressed, suitable for a Homebrew formula.

The bundle identifier is `dev.astrosheep.reminder`. By default the build uses ad-hoc signing. To use an existing signing identity, either pass it explicitly:

```sh
SIGNING_IDENTITY='YOUR_EXISTING_CERTIFICATE_FINGERPRINT' bash scripts/build-app.sh
```

or place its exact 40-hex SHA-1 certificate fingerprint in `~/.config/reminders-cli/signing-identity`. An explicit environment variable takes precedence. An invalid configured fingerprint or unavailable identity fails the build rather than silently falling back to ad-hoc signing. A stable signer and designated requirement can retain TCC consent across updates, but that must be verified on the host; the certificate name alone is not an identity.

Keep `dist/reminder` beside `dist/Reminder.app`. `swift run` is a development build with a deterministic development handshake ID, not a stable signing identity for permissions.

## MCP client configuration

Use the installed executable with the `mcp` argument:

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

For a source build, set `command` to the absolute path of `dist/reminder`. Run `reminder setup` explicitly before using tools; MCP startup does not request permission. MCP uses standard input/output, so launch it through your MCP client and keep stdout reserved for protocol messages. See the [facade and MCP API](facade-api.md) for tool names and schemas.

## Current limitations

Explicit image-byte reads (`reminder image`) are attributed to the packaged `Reminder.app`, not to your terminal, because the isolated worker disclaims caller TCC responsibility. Without Full Disk Access for `Reminder.app`, macOS denies the read and the command reports `permission` (exit 3). Grant Full Disk Access to `Reminder.app` in System Settings > Privacy & Security > Full Disk Access, then retry:

```sh
open "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
```

Ordinary reminder reads and image add/remove do not use this path. If an attachment is missing or not downloaded from iCloud, the command reports `notFound` (exit 2); download it in Reminders and retry. Cross-device iCloud delivery is not verified.
