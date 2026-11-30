#!/bin/zsh
# Publish a signed local release from one committed source tree.
set -euo pipefail
cd "${0:A:h}/.."
destination="${1:-$PWD/build/ResearchLibrary-1.0}"
destination="${destination:a}"
if [[ -e "$destination" || -L "$destination" ]]; then
    print -u2 "Release destination already exists: $destination"
    exit 1
fi
parent="${destination:h}"
mkdir -p "$parent"
stage=$(mktemp -d "$parent/.ResearchLibrary-package.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
revision=$(git rev-parse --verify HEAD)
mkdir "$stage/source" "$stage/product" "$stage/extracted"
git archive --format=tar "$revision" | tar -xf - -C "$stage/source"
cd "$stage/source"
project=ResearchLibrary.xcodeproj
settings=$(xcodebuild -project "$project" -scheme ResearchLibrary -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$stage/derived" -showBuildSettings)
print -r -- "$settings" | awk -F ' = ' '/^ *PRODUCT_BUNDLE_IDENTIFIER = / {ok=($2=="org.researchlibrary.ResearchLibrary")} END{exit !ok}'
print -r -- "$settings" | awk -F ' = ' '/^ *RL_LINK_SCHEME = / {ok=($2=="researchlibrary")} END{exit !ok}'
# Xcode registers intermediate macOS apps with Launch Services. Give that intermediate its
# own identity. The runtime reads the final identity and scheme from the signed bundle plist.
xcodebuild build -project "$project" -scheme ResearchLibrary -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$stage/derived" \
    'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO \
    PRODUCT_BUNDLE_IDENTIFIER=org.researchlibrary.packaging RL_LINK_SCHEME=researchlibrary-build \
    "RL_SOURCE_REVISION=$revision"
app="$stage/product/ResearchLibrary.app"
ditto "$stage/derived/Build/Products/Release/ResearchLibrary.app" "$app"
plist="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string org.researchlibrary.ResearchLibrary "$plist"
plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes -json '["researchlibrary"]' "$plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "org.researchlibrary.ResearchLibrary" ]]
[[ "$(plutil -extract CFBundleURLTypes raw -expect array "$plist")" == "1" ]]
[[ "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes raw -expect array "$plist")" == "1" ]]
[[ "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$plist")" == "researchlibrary" ]]
[[ "$(plutil -extract ResearchLibrarySourceRevision raw "$plist")" == "$revision" ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "1.0" ]]
[[ "$(plutil -extract CFBundleVersion raw "$plist")" == "14" ]]
for resource in AppIcon.icns Assets.car 'Analysis Note.md' 'Research Material.md' Render.bundle/preview.html Render.bundle/preview.js Render.bundle/preview.css Render.bundle/katex.min.js Render.bundle/katex.min.css Render.bundle/markdown-it.min.js; do
    [[ -s "$app/Contents/Resources/$resource" ]]
done
# Check every distributed WOFF2 font referenced by KaTeX, including fonts for scripts and large delimiters.
renderer="$app/Contents/Resources/Render.bundle"
fonts=(${(f)"$(grep -oE 'fonts/[A-Za-z0-9_-]+\.woff2' "$renderer/katex.min.css" | sort -u)"})
(( ${#fonts} > 0 ))
for font in "${fonts[@]}"; do [[ -s "$renderer/$font" ]]; done
for architecture in arm64 x86_64; do
    lipo "$app/Contents/MacOS/ResearchLibrary" -verify_arch "$architecture"
done
codesign --force --sign - --options runtime "$app"
codesign --verify --deep --strict --verbose=2 "$app"
signature=$(codesign --display --verbose=2 "$app" 2>&1)
print -r -- "$signature" | grep -Fxq 'Identifier=org.researchlibrary.ResearchLibrary'
print -r -- "$signature" | grep -Fxq 'Signature=adhoc'
archive=ResearchLibrary-1.0-macOS.zip
# Extended attributes otherwise add AppleDouble files that ordinary ZIP extractors leave
# inside the signed bundle. All required code-signing data is embedded in this release.
ditto -c -k --norsrc --keepParent "$app" "$stage/product/$archive"
unzip -tq "$stage/product/$archive"
unzip -q "$stage/product/$archive" -d "$stage/extracted"
codesign --verify --deep --strict "$stage/extracted/ResearchLibrary.app"
diff -qr "$app" "$stage/extracted/ResearchLibrary.app"
cp docs/RELEASE-NOTES.md "$stage/product/RELEASE-NOTES.md"
cd "$stage/product"
shasum -a 256 "$archive" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
cd "$parent"
swift -e 'import Foundation; try FileManager.default.moveItem(atPath: CommandLine.arguments[1], toPath: CommandLine.arguments[2])' "$stage/product" "$destination"
print "Published $destination from $revision"
