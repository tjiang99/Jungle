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
plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes.0 -string researchlibrary "$plist"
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
lipo -verify_arch arm64 x86_64 "$app/Contents/MacOS/ResearchLibrary"
codesign --force --sign - --options runtime "$app"
codesign --verify --deep --strict --verbose=2 "$app"
archive=ResearchLibrary-1.0-macOS.zip
ditto -c -k --keepParent "$app" "$stage/product/$archive"
unzip -tq "$stage/product/$archive"
ditto -x -k "$stage/product/$archive" "$stage/extracted"
codesign --verify --deep --strict "$stage/extracted/ResearchLibrary.app"
diff -qr "$app" "$stage/extracted/ResearchLibrary.app"
cp docs/RELEASE-NOTES.md "$stage/product/RELEASE-NOTES.md"
cd "$stage/product"
shasum -a 256 "$archive" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
cd "$parent"
swift -e 'import Foundation; try FileManager.default.moveItem(atPath: CommandLine.arguments[1], toPath: CommandLine.arguments[2])' "$stage/product" "$destination"
print "Published $destination from $revision"
