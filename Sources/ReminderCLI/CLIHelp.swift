enum CLIHelp {
    static let overview = """
        reminder — macOS Reminders
        Usage: reminder COMMAND [ARGS] [OPTIONS]

        Read:       find, show, deleted, image, catalog
        Change:     add, edit, done, undo, delete, restore
        Containers: lists, sections, groups, tags, smart-lists, templates
        Automation: batch [--file <path>] (otherwise reads stdin)
        Access:     setup (may prompt), doctor (never prompts)

        Global: --json, -h / --help, -V / --version
        Use -- before literal arguments that start with a dash.
        Run reminder COMMAND --help for flags and examples.
        Exit: 0 ok; 1 input; 2 missing/ambiguous/conflict; 3 permission/sandbox;
              4 unsupported; 5 unknown (do not blindly retry); 6 backend/io/internal.
        """

    private static let reminderFlags = """
        --list --notes --due --start --url --priority none|low|medium|high
        --flagged / --no-flagged, --urgent / --no-urgent, --completed / --no-completed
        --tag --parent --section --assignee --before / --after --image <path>
        --alert <offset> (e.g. 30m, 2h, 2d, 1w, 1mo); dates: YYYY-MM-DD or YYYY-MM-DDTHH:MM[:SS]
        --car in|out OR --place <title> --lat <deg> --lon <deg> [--radius] [--when arriving|leaving] [--address]
        --contact-phone --contact-email
        --repeat hourly|daily|weekly|monthly|yearly [--every] [--weekdays] [--month-days] [--months] [--count | --until]
        """
    private static let listFlags = "[--color] [--icon] [--group] [--pinned | --no-pinned] [--kind standard|groceries] [--sort manual|due|creation|priority|title] [--before | --after]"
    private static let entries: [String: (String, String)] = [
        "find": ("[text] [--text] [--matching word|prefix|exact] [--list] [--smart-list] [--tag / --tags] [--exclude-tag / --exclude-tags] [--tag-match all|any]\n  [--include-completed] [--[no-]completed] [--[no-]flagged] [--[no-]urgent] [--[no-]repeating] [--has-location | --no-location] [--has-due | --no-due] [--limit] [--offset]", "milk --matching word"),
        "show": ("<id|title>...", "id1 id2 --json"),
        "add": ("<title>... [options]\n" + reminderFlags, "'Buy milk' --due 2030-02-03"),
        "edit": ("<id|title> [--title] [--expect-version] [--remove-image <id>] [--clear <fields>] [options]\n" + reminderFlags + "\nClear: notes,due,start,recurrence,alerts,location,contact,url,priority,flagged,urgent,completed,tags,parent,section,assignee", "id --clear notes,start --flagged"),
        "done": ("<id|title>... [--expect-version <token>]", "id1 id2"),
        "undo": ("<id|title>... [--expect-version <token>]", "id"),
        "delete": ("<id|title>... [--expect-version <token>]", "id --expect-version TOKEN"),
        "deleted": ("", "--json"), "restore": ("<id>... [--list <list>]", "id --list Inbox"),
        "image": ("<id|title> <image-id> [--out <path> | --json]", "id image-id --out photo.jpg"),
        "batch": ("[--file <path>]\n  JSON array with one flat operation per item: [{\"op\":\"add\",\"title\":\"Buy milk\"}]", "--file changes.json --json"),
        "catalog": ("", "--json"), "setup": ("", ""), "doctor": ("", "--json"), "version": ("", "--json"),
        "lists": ("[add | edit | clear-completed | delete]", ""),
        "lists add": ("<name> " + listFlags, "Work --color blue"),
        "lists edit": ("<id|name> [--name] [--clear color,icon,group] " + listFlags, "Work --clear color --pinned"),
        "lists clear-completed": ("<id|name> -y|--yes", "Work -y"), "lists delete": ("<id|name> -y|--yes", "Work -y"),
        "sections": ("[--list <list>] | add | edit | delete", "--list Work"),
        "sections add": ("<name> --list <list> [--before <neighbor> | --after <neighbor>]", "Today --list Work --before Later"),
        "sections edit": ("<id|name> --list <list> [--name] [--before | --after]", "Today --list Work --before Later"),
        "sections delete": ("<id|name> --list <list> -y|--yes", "Today --list Work -y"),
        "groups": ("[add | rename | delete]", ""), "groups add": ("<name>", "Personal"),
        "groups rename": ("<id|name> <new-name>", "Old New"), "groups delete": ("<id|name> -y|--yes", "Old -y"),
        "tags": ("[rename | delete]", ""), "tags rename": ("<tag> <new-name>", "old new"), "tags delete": ("<tag> -y|--yes", "old -y"),
        "smart-lists": ("[add | edit | delete]", ""),
        "smart-lists add": ("<name> --filters <json> [--match all|any] [--color] [--icon]", #"Flagged --filters '[{"kind":"flagged","value":true}]'"#),
        "smart-lists edit": ("<id|name> [--name] [--filters <json>] [--match all|any] [--color] [--icon] [--clear color,icon]", "Flagged --clear color"),
        "smart-lists delete": ("<id|name> -y|--yes", "Flagged -y"),
        "templates": ("[add | use | delete]", ""), "templates add": ("<name> --from-list <list> [--include-completed]", "Weekly --from-list Work"),
        "templates use": ("<id|name> [--name <new-list-name>]", "Weekly --name Monday"), "templates delete": ("<id|name> -y|--yes", "Weekly -y"),
    ]

    static func contains(_ command: String) -> Bool { entries[command] != nil }

    static func text(_ command: String?) throws -> String {
        guard let command else { return overview }
        guard let (synopsis, example) = entries[command] else { throw invalid("Unknown command: \(command)") }
        let prefix = "reminder " + command
        return "Usage: \(prefix) \(synopsis) [--json]\nExample: \(prefix) \(example)"
    }
}
