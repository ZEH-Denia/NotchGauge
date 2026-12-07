#!/bin/zsh

set -euo pipefail

if [[ "$#" -ne 2 ]]; then
    print -u2 "Usage: $0 <archives-directory> <release-tag>"
    exit 2
fi

repo="${0:A:h:h}"
archives="${1:A}"
tag="$2"
source_info="$repo/Support/Info.plist"
account=com.zeh.notchgauge
tools="$repo/.build/artifacts/sparkle/Sparkle/bin"
releases="https://github.com/ZEH-Denia/NotchGauge/releases"

value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1"
}

version="$(value "$source_info" CFBundleShortVersionString)"
sequence="$(value "$source_info" CFBundleVersion)"
release_name="NotchGauge-v$version"
expected_tag="v$version"
if [[ "$tag" != "$expected_tag" ]]; then
    print -u2 "Expected tag $expected_tag."
    exit 2
fi

# Prefer a DMG, but never guess between two different signing identities.
archives_found=("$archives/$release_name"{,-adhoc}.dmg(N))
if (( $#archives_found == 0 )); then
    archives_found=("$archives/$release_name"{,-adhoc}.zip(N))
fi
if (( $#archives_found != 1 )); then
    print -u2 "Expected one $release_name release DMG or ZIP in $archives."
    exit 2
fi
archive="$archives_found[1]"
if [[ ! -x "$tools/generate_appcast" || ! -x "$tools/sign_update" || ! -x "$tools/generate_keys" ]]; then
    print -u2 "Run swift package resolve to install the pinned Sparkle tools."
    exit 2
fi

# Verify and sign the same private copy, excluding unrelated files in dist.
stage="$(mktemp -d "$archives/.appcast.XXXXXX")"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]] && ! hdiutil detach "$stage/check"; then
        print -u2 "Could not detach $stage/check. Preserving the staging directory."
        return
    fi
    rm -r -- "$stage"
}
trap cleanup EXIT
mkdir "$stage/input" "$stage/check"
asset="$stage/input/${archive:t}"
ditto "$archive" "$asset"
if [[ "${archive:e}" == dmg ]]; then
    python3 "$repo/scripts/privacy/guard.py" dmg "$asset" --sha256-file "$archive.sha256"
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$stage/check" "$asset"
    mounted=true
else
    ditto -x -k "$asset" "$stage/check"
fi

app="$stage/check/NotchGauge.app"
info="$app/Contents/Info.plist"
widget="$app/Contents/PlugIns/NotchGaugeWidgetExtension.appex/Contents/Info.plist"
codesign --verify --deep --strict "$app"
signature="$(codesign -dv --verbose=4 "$app" 2>&1)"
identity="$(value "$info" NotchGaugeUpdateSigningIdentity)"
if [[ "$identity" == adhoc ]]; then
    [[ "${archive:t:r}" == "$release_name-adhoc" && "$signature" == *"Signature=adhoc"* ]]
    group=group.com.zeh.notchgauge
else
    [[ "${archive:t:r}" == "$release_name" ]]
    [[ "$identity" =~ '^[A-Z0-9]{10}$' && "$identity" == "${NOTCHGAUGE_TEAM_ID:-}" ]]
    [[ "$signature" == *"TeamIdentifier=$identity"* && "$signature" == *"Authority=Developer ID Application:"* ]]
    if [[ "${archive:e}" == dmg ]]; then xcrun stapler validate "$asset"; else xcrun stapler validate "$app"; fi
    group="$identity.com.zeh.notchgauge.shared"
fi
for plist in "$info" "$widget"; do
    [[ "$(value "$plist" CFBundleShortVersionString)" == "$version" ]]
    [[ "$(value "$plist" CFBundleVersion)" == "$sequence" ]]
    [[ "$(value "$plist" NotchGaugeAppGroupIdentifier)" == "$group" ]]
done
[[ "$(value "$info" CFBundleIdentifier)" == "$account" ]]
[[ "$(value "$widget" CFBundleIdentifier)" == "$account.widget" ]]
[[ "$(value "$info" SUFeedURL)" == "$releases/latest/download/appcast.xml" ]]
[[ "$(value "$info" SURequireSignedFeed)" == true ]]
[[ "$(value "$info" SUVerifyUpdateBeforeExtraction)" == true ]]
[[ "$(value "$info" SUEnableAutomaticChecks)" == false ]]
[[ "$(value "$info" SUAllowsAutomaticUpdates)" == true ]]
[[ "$(value "$info" SUAutomaticallyUpdate)" == false ]]
[[ "$(value "$info" SUPublicEDKey)" == "$(value "$source_info" SUPublicEDKey)" ]]
[[ "$(value "$info" SUPublicEDKey)" == "$("$tools/generate_keys" --account "$account" -p)" ]]
if [[ "$mounted" == true ]]; then
    hdiutil detach "$stage/check"
    mounted=false
fi

feed="$stage/appcast.xml"
"$tools/generate_appcast" --account "$account" \
    --download-url-prefix "$releases/download/$tag/" \
    --full-release-notes-url "$releases/tag/$tag" \
    --maximum-deltas 0 -o "$feed" "$stage/input"
"$tools/sign_update" --account "$account" --verify "$feed"
item="/rss/channel/item"
[[ "$(xmllint --xpath "count($item)" "$feed")" == 1 ]]
[[ "$(xmllint --xpath "string($item/*[local-name()='version'])" "$feed")" == "$sequence" ]]
[[ "$(xmllint --xpath "string($item/*[local-name()='shortVersionString'])" "$feed")" == "$version" ]]
[[ "$(xmllint --xpath "string($item/*[local-name()='minimumSystemVersion'])" "$feed")" == 14.0 ]]
[[ "$(xmllint --xpath "string($item/enclosure/@url)" "$feed")" == "$releases/download/$tag/${archive:t}" ]]
ed_signature="$(xmllint --xpath "string($item/enclosure/@*[local-name()='edSignature'])" "$feed")"
"$tools/sign_update" --account "$account" --verify "$asset" "$ed_signature"
cmp -s "$archive" "$asset"
mv -f "$feed" "$archives/appcast.xml"
print "Verified $archives/appcast.xml for ${archive:t}."
