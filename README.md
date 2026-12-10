# reminder

English | [简体中文](README.zh-CN.md)

A native macOS command-line tool for Apple Reminders, with no external dependencies.

Manage scheduled reminders, recurrence, location triggers, shared lists, tags, sections, and smart lists. Much of this isn't exposed by Apple's public `EventKit`, so `reminder` uses the system's `ReminderKit` framework.

Hook it into your agent harness (or just tell your AI to run `reminder --help`) for everyday stuff:

- "I'm making shakshuka and stir-fry tonight, add what I need from the store to Reminders"
- "I'm going to Tokyo for four days next week, put a packing list in Reminders"
- "Remind me two days before this free trial renews so I can cancel it"
- After a weekend brainstorm with AI, turn the takeaways into action items and clean up your messy Reminders inbox

## Install

```sh
brew install astrosheep-zero/tap/reminder
reminder setup
reminder lists
```

Any command asks for macOS Reminders access on first use (up to 25s); `reminder setup` waits longer. Run `reminder lists` to verify it can read your lists.

## Usage

Add a line to `CLAUDE.md` or `AGENTS.md` and let the agent inspect subcommands on demand:

```markdown
Use `/opt/homebrew/bin/reminder` to manage Apple Reminders; run `reminder --help` first to see available commands and usage.
```

Or use it directly in your terminal:

```sh
reminder add 'Pack charger' 'Pack passport' --list Travel --due 2030-05-09
reminder find --list Travel --due 2030-05-09 --no-completed
reminder edit 'Pack charger' --notes 'Bring a spare cable'
```

## Notes

- Ordinary commands need only Reminders access, not root or Full Disk Access. Reading attachment bytes with `reminder image` also needs Full Disk Access for `RemindersBridge.app`.
- Prebuilt Homebrew binaries use ad-hoc signing (not notarized); if an upgrade resets permission, run `reminder setup` again.
- Requires Apple silicon and macOS 26+ (built on macOS's private `ReminderKit` framework, which may change across OS updates).

## Docs

- [Installation and source builds](docs/install.md)
- [CLI commands, flags, and JSON output](docs/cli.md)
- [Supported capabilities and refusals](docs/coverage.md)
- [Architecture](ARCHITECTURE.md)

## Acknowledgments & License

Thanks to [viticci/remctl](https://github.com/viticci/remctl) and the prior ReminderKit research credited in the [native API notes](docs/native-api.md).

[MIT License](LICENSE)
