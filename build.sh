#!/bin/zsh
set -eu
cd -- "${0:A:h}"

mkdir -p build
staging=$(mktemp -d "$PWD/build/.build.XXXXXXXX")
trap 'rm -r -- "$staging"' EXIT

app="$staging/Padverge.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
sdk=$(xcrun --show-sdk-path)
arch=$(uname -m)
objects=()
for source in Sources/*.m; do
    object="$staging/${source:t:r}.o"
    xcrun clang -O2 -fobjc-arc -Wall -Wextra -mmacosx-version-min=14.0 -isysroot "$sdk" \
        -c "$source" -o "$object"
    objects+=("$object")
done
xcrun swiftc -O -parse-as-library -swift-version 5 -target "$arch-apple-macosx14.0" -sdk "$sdk" \
    -module-cache-path "$staging/module-cache" -import-objc-header Sources/SettingsStore.h Sources/*.swift "${objects[@]}" \
    -framework AppKit -framework CoreGraphics -framework ApplicationServices -framework CoreAudio \
    -framework IOKit -framework QuartzCore -framework CoreImage -framework ServiceManagement \
    -o "$app/Contents/MacOS/Padverge"
mkdir -p "$app/Contents/Resources"
cp Resources/Padverge.icns Resources/OnboardingLogo.png "$app/Contents/Resources/"
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$app/Contents/Resources"
codesign --force --sign - "$app"
ditto "$app" "$PWD/build/Padverge.app"
codesign --verify "$PWD/build/Padverge.app"
print -r -- "$PWD/build/Padverge.app"
