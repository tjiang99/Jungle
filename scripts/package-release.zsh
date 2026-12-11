#!/bin/zsh
# Publish a signed universal Jungle (Research Library) macOS release (.app, .zip, .pkg)
# from a committed Git revision without modifying /Applications or user data.
set -euo pipefail
cd "${0:A:h}/.."

version="1.0.7"
build_number="21"
destination="${1:-$PWD/build/Jungle-$version}"
destination="${destination:a}"

if [[ -e "$destination" || -L "$destination" ]]; then
    print -u2 "Release destination already exists: $destination"
    exit 1
fi

parent="${destination:h}"
mkdir -p "$parent"
stage=$(mktemp -d "$parent/.Jungle-package.XXXXXXXX")
cleanup_stage() {
    print -r -- "Removing disposable packaging directory: $stage"
    rm -rf -- "$stage"
}
trap cleanup_stage EXIT

revision=$(git rev-parse --verify HEAD)
mkdir "$stage/source" "$stage/product" "$stage/extracted-zip" "$stage/pkg-root" "$stage/pkg-work"
git archive --format=tar "$revision" | tar -xf - -C "$stage/source"
cd "$stage/source"

project="ResearchLibrary.xcodeproj"
settings=$(xcodebuild -project "$project" -scheme ResearchLibrary -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$stage/derived" -showBuildSettings)
print -r -- "$settings" | awk -F ' = ' '/^ *PRODUCT_NAME = / {ok=($2=="Jungle")} END{exit !ok}'
print -r -- "$settings" | awk -F ' = ' '/^ *PRODUCT_BUNDLE_IDENTIFIER = / {ok=($2=="org.researchlibrary.ResearchLibrary")} END{exit !ok}'
print -r -- "$settings" | awk -F ' = ' '/^ *RL_LINK_SCHEME = / {ok=($2=="researchlibrary")} END{exit !ok}'
print -r -- "$settings" | awk -F ' = ' '/^ *RL_ALIAS_SCHEME = / {ok=($2=="jungle")} END{exit !ok}'

# Give the intermediate Xcode build a throwaway bundle ID and URL schemes so Xcode's
# automatic Launch Services registration never displaces the active handler.
xcodebuild build -project "$project" -scheme ResearchLibrary -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$stage/derived" \
    'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO \
    PRODUCT_BUNDLE_IDENTIFIER=org.researchlibrary.packaging \
    RL_LINK_SCHEME=researchlibrary-build RL_ALIAS_SCHEME=jungle-build \
    "RL_SOURCE_REVISION=$revision"

app="$stage/product/Jungle.app"
ditto "$stage/derived/Build/Products/Release/Jungle.app" "$app"
plist="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string org.researchlibrary.ResearchLibrary "$plist"
plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes -json '["researchlibrary","jungle"]' "$plist"

[[ "$(plutil -extract CFBundleDisplayName raw "$plist")" == "Jungle" ]]
[[ "$(plutil -extract CFBundleName raw "$plist")" == "Jungle" ]]
[[ "$(plutil -extract CFBundleExecutable raw "$plist")" == "Jungle" ]]
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "org.researchlibrary.ResearchLibrary" ]]
[[ "$(plutil -extract CFBundleURLTypes raw -expect array "$plist")" == "1" ]]
[[ "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes raw -expect array "$plist")" == "2" ]]
[[ "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$plist")" == "researchlibrary" ]]
[[ "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.1 raw "$plist")" == "jungle" ]]
[[ "$(plutil -extract ResearchLibrarySourceRevision raw "$plist")" == "$revision" ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]]
[[ "$(plutil -extract CFBundleVersion raw "$plist")" == "$build_number" ]]

for resource in AppIcon.icns Assets.car Credits.rtf 'Analysis Note.md' 'Research Material.md' \
    Render.bundle/preview.html Render.bundle/preview.js Render.bundle/preview.css \
    Render.bundle/katex.min.js Render.bundle/katex.min.css Render.bundle/markdown-it.min.js \
    Render.bundle/LICENSE-KaTeX.txt Render.bundle/LICENSE-markdown-it.txt; do
    [[ -s "$app/Contents/Resources/$resource" ]]
done

renderer="$app/Contents/Resources/Render.bundle"
fonts=(${(f)"$(grep -oE 'fonts/[A-Za-z0-9_-]+\.woff2' "$renderer/katex.min.css" | sort -u)"})
(( ${#fonts} > 0 ))
for font in "${fonts[@]}"; do [[ -s "$renderer/$font" ]]; done

for architecture in arm64 x86_64; do
    lipo "$app/Contents/MacOS/Jungle" -verify_arch "$architecture"
done

sign_identity="${DEVELOPER_ID_APP:--}"
codesign --force --sign "$sign_identity" --options runtime "$app"
codesign --verify --deep --strict --verbose=2 "$app"
signature=$(codesign --display --verbose=2 "$app" 2>&1)
print -r -- "$signature" | grep -Fxq 'Identifier=org.researchlibrary.ResearchLibrary'
if [[ "$sign_identity" == "-" ]]; then
    print -r -- "$signature" | grep -Fxq 'Signature=adhoc'
fi

# 1. Portable ZIP archive (strip AppleDouble/resource-fork xattrs so standard unzip matches byte-for-byte).
archive="Jungle-${version}-macOS.zip"
ditto -c -k --norsrc --keepParent "$app" "$stage/product/$archive"
unzip -tq "$stage/product/$archive"
unzip -q "$stage/product/$archive" -d "$stage/extracted-zip"
codesign --verify --deep --strict "$stage/extracted-zip/Jungle.app"
diff -qr "$app" "$stage/extracted-zip/Jungle.app"

# 2. Simple macOS .pkg application installer targeting /Applications/Jungle.app
#    (non-relocatable, zero scripts, zero background services, zero AppleDouble sidecars,
#     never touches ResearchLibrary.app or user data).
ditto --norsrc "$stage/extracted-zip/Jungle.app" "$stage/pkg-root/Jungle.app"
xattr -cr "$stage/pkg-root/Jungle.app" 2>/dev/null || true
codesign --verify --deep --strict "$stage/pkg-root/Jungle.app"

cat > "$stage/pkg-work/component.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<array>
  <dict>
    <key>BundleHasStrictIdentifier</key>
    <true/>
    <key>BundleIsRelocatable</key>
    <false/>
    <key>BundleIsVersionChecked</key>
    <true/>
    <key>BundleOverwriteAction</key>
    <string>upgrade</string>
    <key>RootRelativeBundlePath</key>
    <string>Jungle.app</string>
  </dict>
</array>
</plist>
PLIST

component_pkg="$stage/pkg-work/Jungle-component.pkg"
COPYFILE_DISABLE=1 pkgbuild \
    --root "$stage/pkg-root" \
    --component-plist "$stage/pkg-work/component.plist" \
    --identifier "org.researchlibrary.Jungle.pkg" \
    --version "$version" \
    --install-location "/Applications" \
    "$component_pkg"

cat > "$stage/pkg-work/Distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>Jungle — Research Library ${version}</title>
    <organization>org.researchlibrary</organization>
    <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
    <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <volume-check>
        <allowed-os-versions>
            <os-version min="14.0"/>
        </allowed-os-versions>
    </volume-check>
    <welcome file="welcome.html" mime-type="text/html"/>
    <readme file="readme.html" mime-type="text/html"/>
    <choices-outline>
        <line choice="default">
            <line choice="org.researchlibrary.Jungle.pkg"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="org.researchlibrary.Jungle.pkg" visible="false">
        <pkg-ref id="org.researchlibrary.Jungle.pkg"/>
    </choice>
    <pkg-ref id="org.researchlibrary.Jungle.pkg" version="${version}" onConclusion="none">Jungle-component.pkg</pkg-ref>
</installer-gui-script>
XML

mkdir -p "$stage/pkg-work/resources"
cat > "$stage/pkg-work/resources/welcome.html" <<HTML
<!doctype html><html><body style="font-family:-apple-system,sans-serif;font-size:13px;line-height:1.45;color:#1f2937;">
<h2 style="color:#143f78;margin-bottom:6px;">Jungle — Research Library ${version}</h2>
<p>This installer places <strong>Jungle.app</strong> into your <strong>/Applications</strong> folder.</p>
<p>Quit Jungle before installing. The installer updates the single app at that path. Your existing catalog, preferences, registered research directories and linked notes keep their separate locations.</p>
</body></html>
HTML

cat > "$stage/pkg-work/resources/readme.html" <<HTML
<!doctype html><html><body style="font-family:-apple-system,sans-serif;font-size:13px;line-height:1.45;color:#1f2937;">
<h3 style="color:#143f78;">Compatibility &amp; First Launch</h3>
<ul>
<li><strong>Existing catalogs:</strong> Jungle preserves the ResearchLibrary catalog format (schema v4), preferences, and backups under <code>~/Library/Application Support/ResearchLibrary/</code>.</li>
<li><strong>Obsidian return links:</strong> Existing <code>researchlibrary://</code> links continue to work alongside the new <code>jungle://</code> alias.</li>
<li><strong>Privacy:</strong> All PDFs, analysis notes, full-text indexes, and Markdown/math rendering stay local on this Mac unless you explicitly authorize public lookup for a reference.</li>
</ul>
</body></html>
HTML

pkg_name="Jungle-${version}-macOS.pkg"
productbuild_args=(
    --distribution "$stage/pkg-work/Distribution.xml"
    --resources "$stage/pkg-work/resources"
    --package-path "$stage/pkg-work"
)
if [[ -n "${DEVELOPER_ID_INSTALLER:-}" ]]; then
    productbuild_args+=(--sign "$DEVELOPER_ID_INSTALLER")
fi
productbuild "${productbuild_args[@]}" "$stage/product/$pkg_name"

# Verify .pkg structure, payload destination, absence of scripts, zero extracted AppleDouble files, and embedded app signature.
pkgutil --expand-full "$stage/product/$pkg_name" "$stage/extracted-pkg"
[[ ! -d "$stage/extracted-pkg/Jungle-component.pkg/Scripts" ]]
grep -q 'install-location="/Applications"' "$stage/extracted-pkg/Jungle-component.pkg/PackageInfo"
if [[ -n "$(find "$stage/extracted-pkg/Jungle-component.pkg/Payload" -name '._*')" ]]; then
    print -u2 "Unexpected AppleDouble files extracted from .pkg payload"
    exit 1
fi
codesign --verify --deep --strict "$stage/extracted-pkg/Jungle-component.pkg/Payload/Jungle.app"
diff -qr "$app" "$stage/extracted-pkg/Jungle-component.pkg/Payload/Jungle.app"

cp docs/RELEASE-NOTES.md "$stage/product/RELEASE-NOTES.md"
cd "$stage/product"
shasum -a 256 "$pkg_name" "$archive" > SHA256SUMS
shasum -a 256 -c SHA256SUMS

cd "$parent"
swift -e 'import Foundation; try FileManager.default.moveItem(atPath: CommandLine.arguments[1], toPath: CommandLine.arguments[2])' "$stage/product" "$destination"
print "Published $destination from $revision"
