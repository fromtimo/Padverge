#!/bin/sh
set -eu

clean_install=true
case "${1:-}" in
    "") ;;
    --keep-settings) clean_install=false ;;
    *) printf 'Usage: %s [--keep-settings]\n' "$0" >&2; exit 2 ;;
esac
if [ "$#" -gt 1 ]; then
    printf 'Usage: %s [--keep-settings]\n' "$0" >&2
    exit 2
fi

cd "$(dirname "$0")"
project_dir=$(pwd -P)
applications_dir=/Applications
app_name=Padverge.app
bundle_id=local.trackpadlight.app
built_app="$project_dir/build/$app_name"
installed_app="$applications_dir/$app_name"
legacy_app="$applications_dir/TrackpadLight.app"
staging_dir="$applications_dir/.Padverge-install"
previous_app="$staging_dir/previous.app"
previous_legacy_app="$staging_dir/previous-legacy.app"
replacement_installed=false

if ! mkdir "$staging_dir"; then
    printf 'Cannot prepare %s. Check permissions or whether another installation is running.\n' "$staging_dir" >&2
    exit 1
fi

bundle_exists() {
    [ -e "$1" ] || [ -L "$1" ]
}

restore_bundle() {
    if bundle_exists "$1"; then
        if bundle_exists "$2" || ! mv "$1" "$2"; then
            printf 'Could not restore the previous version. It is saved at %s\n' "$1" >&2
            return 1
        fi
    fi
}

cleanup() {
    if [ "$replacement_installed" = false ]; then
        restored=true
        restore_bundle "$previous_app" "$installed_app" || restored=false
        restore_bundle "$previous_legacy_app" "$legacy_app" || restored=false
        [ "$restored" = true ] || return 1
    fi
    rm -rf "$staging_dir"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

for candidate in "$installed_app" "$legacy_app"; do
    if bundle_exists "$candidate"; then
        if ! installed_id=$(plutil -extract CFBundleIdentifier raw "$candidate/Contents/Info.plist") ||
            [ "$installed_id" != "$bundle_id" ]; then
            printf 'The existing bundle at %s does not match %s.\n' "$candidate" "$bundle_id" >&2
            exit 1
        fi
    fi
done

"$project_dir/build.sh"
ditto "$built_app" "$staging_dir/$app_name"
codesign --verify --strict "$staging_dir/$app_name"

osascript -l JavaScript - "$bundle_id" <<'JXA'
ObjC.import('AppKit');

function run(args) {
    const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier(args[0]);
    for (let i = 0; i < apps.count; i++) {
        apps.objectAtIndex(i).terminate;
    }
    const deadline = Date.now() + 10000;
    while ($.NSRunningApplication.runningApplicationsWithBundleIdentifier(args[0]).count > 0) {
        if (Date.now() >= deadline) {
            throw new Error('Padverge did not quit within 10 seconds.');
        }
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1));
    }
}
JXA

if bundle_exists "$installed_app"; then
    mv "$installed_app" "$previous_app"
fi
if bundle_exists "$legacy_app"; then
    mv "$legacy_app" "$previous_legacy_app"
fi
mv "$staging_dir/$app_name" "$installed_app"
replacement_installed=true

if [ "$clean_install" = true ]; then
    # Removing the bundle does not remove its preferences or macOS permission grants.
    if defaults read "$bundle_id" >/dev/null 2>&1; then
        defaults delete "$bundle_id"
    fi
    if ! tccutil reset All "$bundle_id"; then
        printf 'Could not reset macOS permissions for %s. Padverge will still show onboarding.\n' "$bundle_id" >&2
    fi
fi

open -n "$installed_app"
