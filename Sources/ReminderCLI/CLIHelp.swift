enum CLIHelp {
    static let overview = """
        reminder — macOS Reminders
        Usage: reminder COMMAND [ARGS] [OPTIONS] [--json]

        Read:       find, show, deleted, image, catalog
        Change:     add, edit, done, undo, delete, restore
        Containers: lists, sections, groups, tags, smart-lists, templates
        Access:     first use of any command may prompt; setup waits longer; doctor never prompts

        Targets: <id> or exact <title|name>; pass <id> when names repeat.
          show and add/edit/done/undo/delete/restore take multiple targets.
        Dates: local civil YYYY-MM-DD or YYYY-MM-DDTHH:MM[:SS], no Z/+08:00.
        Booleans: negate with --no-<flag> (--no-completed, --no-due, --unassigned,
          --top-level, --no-reverse), never --flag=false. Deletes need -y/--yes.
        Examples: find --today --overdue   add 'Buy milk' --due 2030-02-03
          edit A --due 2030-02-03T09:30 --priority high   done A B   lists

        Global: --json, -h / --help, -V / --version
        Use -- before literal arguments that start with a dash.
        Run reminder COMMAND --help for flags and examples.
        Exit: 0 ok; 1 input; 2 missing/ambiguous/conflict; 3 permission/sandbox;
              4 unsupported; 5 unknown (do not blindly retry); 6 backend/io/internal.
        """

    private static let reminderFlags = """
          --list <id|name> --notes <text> --due <date> --start <date> --url <url> --priority none|low|medium|high
          --flagged | --no-flagged; --urgent | --no-urgent; --completed | --no-completed
          --tag / --tags <tag> (repeatable or CSV), --parent <id|title>, --section <id|name>, --assignee <id|name|me>
          --first | --last | --before <neighbor> | --after <neighbor>; --image <path> (repeatable)
          An omitted --list, --section or --parent follows an explicit --before/--after neighbor.
          --alert / --alerts <offset> (e.g. 30m, 2h, 2d, 1w, 1mo); dates: YYYY-MM-DD[THH:MM[:SS]], no timezone
          --car in|out | --place <title> --lat <deg> --lon <deg> [--radius <meters>] [--when arriving|leaving] [--address <text>]
          --contact-phone <number> and --contact-email <address> (repeatable)
          --repeat hourly|daily|weekly|yearly|monthly [--every <N>] [--weekdays <CSV, e.g. mon,-1fri>] [--month-days <CSV>] [--months <CSV>] [--count <N> | --until <day>]
        """
    private static let listFlags = "[--color red|orange|yellow|green|blue|purple|brown|gray|pink|indigo|rose|teal|light-blue|#RRGGBB] [--icon <sf-symbol>] [--group <id|name>] [--pinned | --no-pinned] [--kind standard|groceries] [--sort manual|due|creation|priority|title] [--reverse | --no-reverse] [--first | --last | --before <neighbor> | --after <neighbor>]"
    private static let smartFlags = """
          --tag / --tags <tag> (repeatable or CSV), --tag-match all|any (requires tags; default all)
          --priority / --priorities low|medium|high (repeatable or CSV)
          --flagged | --no-flagged; --list / --lists <id|name> (repeatable; no comma splitting)
          --no-location | --car in|out
          Choose one date mode: --no-due | --has-due | --due <day> | [--due-from <day>] [--due-before <day>]
                              | --due-in <N><h|d|w|mo> | --due-past <N><h|d|w|mo>
          Days use YYYY-MM-DD; ranges start inclusive and end exclusive.
        """
    private static let entries: [String: (String, String)] = [
        "find": ("""
        [<text> | --text <text>] [options]
          --matching word|prefix|exact (requires text), --list <id|name>
          --tag / --tags <tag>, --exclude-tag / --exclude-tags <tag> (repeatable or CSV), --tag-match all|any
          --include-completed; --completed | --no-completed; --flagged | --no-flagged; --urgent | --no-urgent; --repeating | --no-repeating
          --has-location | --no-location; --has-due | --no-due; --priority none|low|medium|high
          --due <date> | [--due-from <date>] [--due-before <date>]; dates use YYYY-MM-DD[THH:MM[:SS]], no timezone
          --due matches a whole civil day or exact date-time. Bounds start inclusive/end exclusive; incompatible with --no-due.
          --today | --overdue (today's civil day, or past due; all-day items are overdue only after their day passes; combine for the union)
          --today/--overdue are incompatible with due and --no-due
          --section <id|name> | --no-section; --assignee <id|name|me> (repeatable) | --unassigned | --has-assignee
          --parent <id|title> | --top-level | --no-parent; --subtasks (= --has-parent); --has-children | --no-children
          --sort due|start|priority|creation|modified|completed|title [--reverse]
          --section and --parent push their list down when --list is omitted. Sorting precedes --limit/--offset; missing dates sort last.
          --smart-list <id|name> (only with --include-completed, --sort/--reverse and pagination)
          --limit <positive integer> (default 100), --offset <nonnegative integer> (default 0)
        """, "milk --priority high --due-from 2030-02-03"),
        "show": ("<id|title>... [--subtasks | --include-subtasks]", "id1 id2 --subtasks --json"),
        "add": ("<title>... [options]\n" + reminderFlags, "'Buy milk' --due 2030-02-03"),
        "edit": ("<id|title>... [--title <title>] [--remove-image <id>] [--add-tag/--add-tags <tag>] [--remove-tag/--remove-tags <tag>] [--clear <fields>] [options]\n" + reminderFlags
            + "\nClear: notes,due,start,repeat,alert,location,contact,url,priority,flagged,urgent,completed,tag,parent,section,assignee (aliases: recurrence,alerts,tags)\n"
            + "Tag deltas keep untouched tags and cannot combine with --tag/--clear tag.\n"
            + "--remove-image and ordering flags require one target.\n"
            + "--clear due also clears omitted repeat/alert/urgent; date-only --due clears omitted urgent.", "id1 id2 --add-tag errands --remove-tags old"),
        "done": ("<id|title>...", "id1 id2"),
        "undo": ("<id|title>...", "id"),
        "delete": ("<id|title>...", "id"),
        "deleted": ("", "--json"), "restore": ("<id>... [--list <list>]", "id --list Inbox"),
        "image": ("<id|title> <image-id> [--out <path>]\n  Requires --out or --json.", "id image-id --out photo.jpg"),
        "catalog": ("", "--json"), "setup": ("", ""), "doctor": ("", "--json"), "version": ("", "--json"),
        "lists": ("[add | edit | clear-completed | delete]\n  clear-completed <id|name> -y: remove all completed reminders from a list without deleting the list.", ""),
        "lists add": ("<name> " + listFlags, "Work --color blue"),
        "lists edit": ("<id|name> [--name <new-name>] [--clear color,icon,group] " + listFlags, "Work --clear color --pinned"),
        "lists clear-completed": ("<id|name> -y|--yes", "Work -y"), "lists delete": ("<id|name> -y|--yes", "Work -y"),
        "sections": ("[--list <list>] | add | edit | delete", "--list Work"),
        "sections add": ("<name> --list <list> [--first | --last | --before <neighbor> | --after <neighbor>]", "Top --list Work --first"),
        "sections edit": ("<id|name> --list <list> [--name <new-name>] [--first | --last | --before <neighbor> | --after <neighbor>]", "Today --list Work --last"),
        "sections delete": ("<id|name> --list <list> -y|--yes", "Today --list Work -y"),
        "groups": ("[add | edit | delete]", ""), "groups add": ("<name>", "Personal"),
        "groups edit": ("<id|name> --name <new-name>", "Old --name New"), "groups delete": ("<id|name> -y|--yes", "Old -y"),
        "tags": ("[edit | delete]", ""), "tags edit": ("<tag> --name <new-name>", "old --name new"), "tags delete": ("<tag> -y|--yes", "old -y"),
        "smart-lists": ("[add | edit | delete]", ""),
        "smart-lists add": ("<name> [--match all|any] [--color red|orange|yellow|green|blue|purple|brown|gray|pink|indigo|rose|teal|light-blue|#RRGGBB] [--icon <sf-symbol>] <one or more filters>\n" + smartFlags, "Flagged --flagged"),
        "smart-lists edit": ("<id|name> [--name <new-name>] [--match all|any] [--color red|orange|yellow|green|blue|purple|brown|gray|pink|indigo|rose|teal|light-blue|#RRGGBB] [--icon <sf-symbol>] [--clear <fields>] [filters]\n"
            + smartFlags + "\n  Replace only supplied filter families. Keep at least one filter.\n  Clear: color,icon,tag,date,priority,flagged,list,location (aliases: tags,due,priorities,lists)", "Flagged --clear color --no-flagged"),
        "smart-lists delete": ("<id|name> -y|--yes", "Flagged -y"),
        "templates": ("[add | use | delete]", ""), "templates add": ("<name> --from-list <list> [--include-completed]", "Weekly --from-list Work"),
        "templates use": ("<id|name> [--name <new-list-name>]", "Weekly --name Monday"), "templates delete": ("<id|name> -y|--yes", "Weekly -y"),
    ]

    private static let descriptions: [String: String] = [
        "catalog": "Returns all container IDs and names: lists, groups, sections, tags, smart-lists, templates.\n  Use IDs from catalog output as targets in other commands.",
        "setup": "Requests Reminders access and prints diagnostics, waiting longer than normal commands (which prompt on first use and give up after 25s).",
    ]

    static func contains(_ command: String) -> Bool { entries[command] != nil }

    static func text(_ command: String?) throws -> String {
        guard let command else { return overview }
        guard let (synopsis, example) = entries[command] else { throw CommandHint.topic(command) }
        let prefix = "reminder " + command
        let lines = synopsis.split(separator: "\n", maxSplits: 1)
        let usage = "Usage: \(prefix)" + (lines.first.map { " " + $0 } ?? "") + " [--json]"
        let desc = descriptions[command].map { "\n" + $0 } ?? ""
        return usage + (lines.count == 2 ? "\n" + lines[1] : "") + desc + (example.isEmpty ? "" : "\nExample: \(prefix) \(example)")
    }
}
