#!/bin/zsh
set -eu
cd -- "${0:A:h:h}"
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
xcrun clang -fobjc-arc -Wall -Wextra -Wno-unused-parameter -mmacosx-version-min=14.0 -I Sources \
    Tests/GestureTests.m Sources/{SettingsStore,Hardware,LevelIndicator}.m \
    -framework AppKit -framework CoreGraphics -framework ApplicationServices -framework CoreAudio \
    -framework IOKit -framework QuartzCore -framework CoreImage -o "$test_dir/GestureTests"
"$test_dir/GestureTests" "$test_dir/settings.plist"
"$test_dir/GestureTests" "$test_dir/settings.plist" verify
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$test_dir/cache" Sources/OnboardingModel.swift Tests/OnboardingTests.swift \
    -o "$test_dir/OnboardingTests"
"$test_dir/OnboardingTests"
