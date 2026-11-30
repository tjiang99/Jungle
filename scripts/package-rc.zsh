#!/bin/zsh
# Build a separate offline release bundle and verify its ZIP round trip.
set -euo pipefail
cd "${0:A:h}/.."
product="build/ResearchLibrary-1.0-rc2"
archive="build/ResearchLibrary-1.0-rc2-macOS.zip"
if [[ -e "$product" || -e "$archive" ]]; then
    print -u2 "A release is already present. Choose a fresh checkout to package again."
    exit 1
fi
# Inspect the target before building. Xcode registers built apps with Launch Services.
settingsDir=$(mktemp -d)
trap 'rm -rf -- "$settingsDir"' EXIT
settings=$(xcodebuild -project ResearchLibrary.xcodeproj -scheme ResearchLibrary -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$settingsDir" -showBuildSettings)
if ! print -r -- "$settings" | awk -F ' = ' '
    /^ *MARKETING_VERSION = / {version=($2=="1.0-rc2")}
    /^ *PRODUCT_BUNDLE_IDENTIFIER = / {bundle=($2=="org.researchlibrary.ResearchLibrary.candidate")}
    /^ *RL_LINK_SCHEME = / {scheme=($2=="researchlibrary-rc")}
    END {exit !(version && bundle && scheme)}'
then
    print -u2 "RC2 packaging requires the historical 1.0-rc2 Release target. Use scripts/package-release.zsh for v1.0."
    exit 1
fi
rm -r -- "$settingsDir"
trap - EXIT
mkdir -p build
xcodebuild build -scheme ResearchLibrary -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath .build-v1-rc2-release 'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO
staging=$(mktemp -d "$PWD/build/.rc-package-XXXXXXXX")
trap 'rmdir "$staging" 2>/dev/null || true' EXIT
mkdir -p "$staging/ResearchLibrary-1.0-rc2" "$staging/extracted"
app="$staging/ResearchLibrary-1.0-rc2/ResearchLibrary.app"
ditto .build-v1-rc2-release/Build/Products/Release/ResearchLibrary.app "$app"
plist="$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "1.0-rc2" ]]
[[ "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$plist")" == "researchlibrary-rc" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "org.researchlibrary.ResearchLibrary.candidate" ]]
architectures=" $(lipo -archs "$app/Contents/MacOS/ResearchLibrary") "
[[ "$architectures" == *" arm64 "* && "$architectures" == *" x86_64 "* ]]
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$staging/Release.zip"
unzip -tq "$staging/Release.zip"
ditto -x -k "$staging/Release.zip" "$staging/extracted"
restored="$staging/extracted/ResearchLibrary.app"
codesign --verify --deep --strict "$restored"
cmp "$restored/Contents/MacOS/ResearchLibrary" "$app/Contents/MacOS/ResearchLibrary"
mv "$staging/ResearchLibrary-1.0-rc2" "$product"
mv "$staging/Release.zip" "$archive"
# Keep only the published bundle and archive after successful verification.
rm -r "$staging/extracted"
shasum -a 256 "$archive"
lipo -archs "$product/ResearchLibrary.app/Contents/MacOS/ResearchLibrary"
