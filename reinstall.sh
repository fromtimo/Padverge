#!/bin/sh
set -eu

cd "$(dirname "$0")"
project_dir=$(pwd -P)
applications_dir=/Applications
app_name=TrackpadLight.app
bundle_id=local.trackpadlight.app
built_app="$project_dir/build/$app_name"
installed_app="$applications_dir/$app_name"
staging_dir="$applications_dir/.TrackpadLight-install"
previous_app="$staging_dir/previous.app"

if ! mkdir "$staging_dir"; then
    printf 'Cannot prepare %s. Check permissions or whether another installation is running.\n' "$staging_dir" >&2
    exit 1
fi

cleanup() {
    if [ -e "$previous_app" ] || [ -L "$previous_app" ]; then
        if [ ! -e "$installed_app" ] && [ ! -L "$installed_app" ]; then
            if ! mv "$previous_app" "$installed_app"; then
                printf 'Could not restore the previous version. It is saved at %s\n' "$previous_app" >&2
                return 1
            fi
        fi
    fi
    rm -rf "$staging_dir"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

if [ -e "$installed_app" ] || [ -L "$installed_app" ]; then
    if ! installed_id=$(plutil -extract CFBundleIdentifier raw "$installed_app/Contents/Info.plist") ||
        [ "$installed_id" != "$bundle_id" ]; then
        printf 'The existing bundle at %s does not match %s.\n' "$installed_app" "$bundle_id" >&2
        exit 1
    fi
fi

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
            throw new Error('TrackpadLight did not quit within 10 seconds.');
        }
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1));
    }
}
JXA

if [ -e "$installed_app" ] || [ -L "$installed_app" ]; then
    mv "$installed_app" "$previous_app"
fi
mv "$staging_dir/$app_name" "$installed_app"
open -n "$installed_app"
