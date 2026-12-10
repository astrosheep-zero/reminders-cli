#!/bin/bash
# Build/sign only our local distribution. Never install, launch, or request access.
set -euo pipefail
cd "$(dirname "$0")/.."
archive=''
build_args=()
while (($#)); do
    case "$1" in
        --archive)
            [[ $# -ge 2 && -n "$2" ]] || { echo 'Usage: --archive <path.tar.gz>' >&2; exit 1; }
            archive="$2"; shift 2;;
        *) build_args+=("$1"); shift;;
    esac
done
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || {
    echo 'Requires macOS 26+ on Apple silicon.' >&2; exit 1;
}
if [[ -n "$archive" ]]; then
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
    [[ "$archive" == *"v$version"* ]] || {
        echo "Archive name must contain v$version (e.g. reminders-cli-v$version.tar.gz): $archive" >&2; exit 1;
    }
fi
swift build -c release "${build_args[@]+"${build_args[@]}"}"
bin_dir="$(swift build -c release "${build_args[@]+"${build_args[@]}"}" --show-bin-path)"
[[ ! -L dist && ! -L dist/reminder ]] || {
    echo 'Refusing symlinked distribution directory or wrapper.' >&2; exit 1;
}
mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/RemindersBridge.app"
mkdir -p "$app/Contents/MacOS"
cp "$bin_dir/reminder" "$app/Contents/MacOS/reminder"
cp Resources/Info.plist "$app/Contents/Info.plist"
notices="$app/Contents/Resources/Licenses"
mkdir -p "$notices"
cp LICENSE "$notices/reminders-cli.txt"
build_id="$(uuidgen)"
/usr/libexec/PlistBuddy -c "Set :ReminderBuildID $build_id" "$app/Contents/Info.plist"
identity="${SIGNING_IDENTITY:-}"
if [[ -z "$identity" && -f "$HOME/.config/reminders-cli/signing-identity" ]]; then
    identity="$(< "$HOME/.config/reminders-cli/signing-identity")"
    [[ "$identity" =~ ^[[:xdigit:]]{40}$ ]] || {
        echo 'Invalid local signing fingerprint; refusing ad-hoc fallback.' >&2; exit 1;
    }
fi
identity="${identity:--}"
if [[ "$identity" == - ]]; then
    echo 'Note: ad-hoc signing active; rebuilds or upgrades change code identity and may require re-running reminder setup.' >&2
fi
codesign --force --sign "$identity" --options runtime \
    --entitlements Resources/Reminder.entitlements "$app"
plutil -lint "$app/Contents/Info.plist"
codesign --verify --strict "$app"
# Replace local build output only. No Applications/PATH/keychain/TCC changes.
if [[ -e dist/RemindersBridge.app ]]; then
    [[ -d dist/RemindersBridge.app && ! -L dist/RemindersBridge.app ]] || {
        echo 'Refusing unexpected dist/RemindersBridge.app file or symlink.' >&2; exit 1;
    }
    rm -rf dist/RemindersBridge.app
fi
mv "$app" dist/RemindersBridge.app
cat > dist/reminder <<'WRAPPER'
#!/bin/sh
set -eu
here="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
exec "$here/RemindersBridge.app/Contents/MacOS/reminder" "$@"
WRAPPER
chmod 755 dist/reminder
if [[ -n "$archive" ]]; then
    mkdir -p "$(dirname "$archive")"
    COPYFILE_DISABLE=1 tar -czf "$archive" -C dist RemindersBridge.app reminder
    printf 'Archived dist/RemindersBridge.app and dist/reminder to %s.\n' "$archive"
fi
printf 'Built dist/RemindersBridge.app and dist/reminder (buildID %s). Not installed.\n' "$build_id"
