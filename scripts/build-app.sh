#!/bin/zsh

set -euo pipefail

preview=false
adhoc=false
format=zip
while (( $# )); do
    case "$1" in
        --preview) preview=true; adhoc=true ;;
        --adhoc) adhoc=true ;;
        --dmg) format=dmg ;;
        *) print -u2 "Usage: $0 [--preview | --adhoc] [--dmg]"; exit 2 ;;
    esac
    shift
done

repo="${0:A:h:h}"
cd "$repo"
info="$repo/Support/Info.plist"
derived="${NOTCHGAUGE_DERIVED_DATA:-$repo/.build/notchgauge-distribution}"
derived="${derived:A}"
dist="$repo/dist"

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1"
}

version="$(plist_value "$info" CFBundleShortVersionString)"
internal_build="$(plist_value "$info" CFBundleVersion)"
release_name="NotchGauge-v$version"
team="${NOTCHGAUGE_TEAM_ID:-}"
identity="${CODESIGN_IDENTITY:-}"
profile="${NOTARY_PROFILE:-}"
sign_options=(--force)

if [[ "$preview" == true ]]; then
    release_name="$release_name-preview"
elif [[ "$adhoc" == true ]]; then
    release_name="$release_name-adhoc"
fi
if [[ "$adhoc" == true ]]; then
    group=group.com.zeh.notchgauge
    sign_options+=(--sign - --timestamp=none)
else
    if [[ -z "$identity" || -z "$profile" || ! "$team" =~ '^[A-Z0-9]{10}$' ]]; then
        print -u2 "Distribution requires CODESIGN_IDENTITY, NOTARY_PROFILE and NOTCHGAUGE_TEAM_ID."
        print -u2 "Use --adhoc for an ad-hoc-signed release without Apple notarization."
        exit 2
    fi
    inventory="$(security find-identity -v -p codesigning)"
    if ! print -r -- "$inventory" | awk -v id="$identity" '
        /Developer ID Application:/ && ($2 == id || index($0, "\"" id "\"")) { found++ }
        END { exit(found != 1) }
    '; then
        print -u2 "Provide one valid Developer ID Application identity."
        exit 2
    fi
    group="$team.com.zeh.notchgauge.shared"
    sign_options+=(--sign "$identity" --options runtime --timestamp)
fi

mkdir -p "$dist"
artifact="$release_name.$format"
archive="$dist/$artifact"
checksum="$archive.sha256"
if [[ -e "$archive" || -e "$checksum" ]]; then
    print -u2 "Archive or checksum already exists. Increment the release version."
    exit 2
fi

stage="$(mktemp -d "$dist/.stage.XXXXXX")"
mountpoint="$stage/mounted"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]] && ! hdiutil detach "$mountpoint"; then
        print -u2 "Could not detach $mountpoint. Preserving the staging directory."
        return
    fi
    rm -r -- "$stage"
}
trap cleanup EXIT

xcodebuild -project QuotaView.xcodeproj -scheme NotchGauge -configuration Release \
    -xcconfig Configs/Distribution.xcconfig -destination 'generic/platform=macOS' \
    -derivedDataPath "$derived" ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    NOTCHGAUGE_TEAM_ID="$team" NOTCHGAUGE_APP_GROUP_ID="$group" build

app="$stage/NotchGauge.app"
/usr/bin/ditto "$derived/Build/Products/Release/NotchGauge.app" "$app"
contents="$app/Contents"
frameworks="$contents/Frameworks"
resources="$contents/Resources"
widget="$contents/PlugIns/NotchGaugeWidgetExtension.appex"
helper="$contents/Helpers/NotchGaugeActivityHook"
sparkle="$frameworks/Sparkle.framework/Versions/B"

if [[ "$preview" == true ]]; then
    plutil -replace SUAllowsAutomaticUpdates -bool false "$contents/Info.plist"
    plutil -remove SUFeedURL "$contents/Info.plist"
    plutil -remove SUPublicEDKey "$contents/Info.plist"
else
    update_identity="$team"
    if [[ "$adhoc" == true ]]; then update_identity=adhoc; fi
    plutil -insert NotchGaugeUpdateSigningIdentity -string "$update_identity" "$contents/Info.plist"
fi

install -m 0644 LICENSE "$resources/LICENSE"
install -m 0644 LICENSES/MIT.txt "$resources/QuotaView-Legacy-MIT.txt"
install -m 0644 LICENSES/Sparkle.txt "$resources/Sparkle-LICENSE.txt"
install -m 0644 LICENSES/Yams.txt "$resources/Yams-LICENSE.txt"
"$repo/scripts/build-media-adapter.sh" "$app"

# The linker's debug map contains absolute object paths. Keep dSYMs in DerivedData.
for binary in "$contents/MacOS/NotchGauge" "$helper" \
    "$widget/Contents/MacOS/NotchGaugeWidgetExtension" \
    "$frameworks/NotchGaugeCore.framework/Versions/A/NotchGaugeCore"; do
    xcrun strip -S "$binary"
done

codesign "${sign_options[@]}" "$sparkle/XPCServices/Installer.xpc"
codesign "${sign_options[@]}" --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
codesign "${sign_options[@]}" "$sparkle/Autoupdate"
codesign "${sign_options[@]}" "$sparkle/Updater.app"
for framework in "$frameworks"/*.framework; do
    codesign "${sign_options[@]}" "$framework"
done
codesign "${sign_options[@]}" "$helper"

sign_with_group() {
    local bundle="$1" entitlements="$stage/${2:t}"
    cp "$2" "$entitlements"
    /usr/libexec/PlistBuddy -c "Set :com.apple.security.application-groups:0 $group" "$entitlements"
    codesign "${sign_options[@]}" --entitlements "$entitlements" "$bundle"
}

sign_with_group "$widget" Support/QuotaViewWidget.entitlements
sign_with_group "$app" Support/QuotaView.entitlements

# Include bundled dependencies and resources. Never print a matched path.
for item in "$app"/**/*(.D); do
    if LC_ALL=C grep -aFq -e "$repo/" -e "$derived/" -e "$HOME/" -- "$item"; then
        print -u2 "Local build path found in ${item:t}."
        exit 3
    elif [[ $? != 1 ]]; then
        print -u2 "Cannot scan ${item:t} for local build paths."
        exit 3
    fi
done

if [[ "$adhoc" == false ]]; then
    details="$(codesign -dv --verbose=4 "$app" 2>&1)"
    if ! print -r -- "$details" | grep -Fxq "TeamIdentifier=$team"; then
        print -u2 "Signing certificate does not match NOTCHGAUGE_TEAM_ID."
        exit 3
    fi
fi

if [[ "$format" == dmg ]]; then
    mkdir "$stage/image" "$mountpoint"
    /usr/bin/ditto "$app" "$stage/image/NotchGauge.app"
    ln -s /Applications "$stage/image/Applications"
    hdiutil create "$stage/$artifact" -srcfolder "$stage/image" -volname NotchGauge -fs HFS+ -format UDZO
    if [[ "$adhoc" == false ]]; then
        codesign --force --sign "$identity" --timestamp "$stage/$artifact"
        xcrun notarytool submit "$stage/$artifact" --keychain-profile "$profile" --wait
        xcrun stapler staple "$stage/$artifact"
        xcrun stapler validate "$stage/$artifact"
        codesign --verify --strict "$stage/$artifact"
    fi
    hdiutil verify "$stage/$artifact"
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$mountpoint" "$stage/$artifact"
    mounted=true
    [[ "$(readlink "$mountpoint/Applications")" == /Applications ]]
    verified="$mountpoint/NotchGauge.app"
else
    if [[ "$adhoc" == false ]]; then
        /usr/bin/ditto -c -k --keepParent "$app" "$stage/notary.zip"
        xcrun notarytool submit "$stage/notary.zip" --keychain-profile "$profile" --wait
        xcrun stapler staple "$app"
    fi
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$artifact"
    /usr/bin/ditto -x -k "$stage/$artifact" "$stage/verify"
    verified="$stage/verify/NotchGauge.app"
fi
verified_contents="$verified/Contents"
verified_widget="$verified_contents/PlugIns/NotchGaugeWidgetExtension.appex/Contents"
app_info="$verified_contents/Info.plist"
widget_info="$verified_widget/Info.plist"

codesign --verify --deep --strict "$verified"
[[ "$(plist_value "$app_info" CFBundleIdentifier)" == com.zeh.notchgauge ]]
[[ "$(plist_value "$widget_info" CFBundleIdentifier)" == com.zeh.notchgauge.widget ]]
[[ "$(plist_value "$app_info" NSHumanReadableCopyright)" == "© 2026 ZEH-Denia" ]]
if [[ "$preview" == true ]]; then
    [[ "$(plist_value "$app_info" SUEnableAutomaticChecks)" == false ]]
    if plist_value "$app_info" SUFeedURL >/dev/null 2>&1 || plist_value "$app_info" SUPublicEDKey >/dev/null 2>&1; then
        print -u2 "Preview builds must not use the release update channel."
        exit 3
    fi
else
    [[ "$(plist_value "$app_info" NotchGaugeUpdateSigningIdentity)" == "$update_identity" ]]
    [[ "$(plist_value "$app_info" SUEnableAutomaticChecks)" == false ]]
    [[ "$(plist_value "$app_info" SUAllowsAutomaticUpdates)" == true ]]
    [[ "$(plist_value "$app_info" SUAutomaticallyUpdate)" == false ]]
    [[ "$(plist_value "$app_info" SURequireSignedFeed)" == true ]]
    [[ "$(plist_value "$app_info" SUVerifyUpdateBeforeExtraction)" == true ]]
    [[ "$(plist_value "$app_info" SUFeedURL)" == "$(plist_value "$info" SUFeedURL)" ]]
    [[ "$(plist_value "$app_info" SUPublicEDKey)" == "$(plist_value "$info" SUPublicEDKey)" ]]
fi
for plist in "$app_info" "$widget_info"; do
    [[ "$(plist_value "$plist" CFBundleShortVersionString)" == "$version" ]]
    [[ "$(plist_value "$plist" CFBundleVersion)" == "$internal_build" ]]
    [[ "$(plist_value "$plist" NotchGaugeAppGroupIdentifier)" == "$group" ]]
done
for executable in \
    "$verified_contents/MacOS/NotchGauge" \
    "$verified_widget/MacOS/NotchGaugeWidgetExtension" \
    "$verified_contents/Helpers/NotchGaugeActivityHook" \
    "$verified_contents/Frameworks/Sparkle.framework/Versions/B/Sparkle" \
    "$verified_contents/Frameworks/NotchGaugeCore.framework/Versions/A/NotchGaugeCore" \
    "$verified_contents/Frameworks/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter"; do
    architectures="$(/usr/bin/lipo -archs "$executable")"
    [[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]]
done
for resource in AppIcon.icns Assets.car LICENSE QuotaView-Legacy-MIT.txt Sparkle-LICENSE.txt Yams-LICENSE.txt MediaRemoteAdapter-LICENSE.txt mediaremote-adapter.pl; do
    [[ -s "$verified_contents/Resources/$resource" ]]
done
/usr/bin/perl -c "$verified_contents/Resources/mediaremote-adapter.pl"

if [[ "$adhoc" == false ]]; then
    if [[ "$format" == zip ]]; then xcrun stapler validate "$verified"; fi
    syspolicy_check distribution "$verified"
fi

if [[ "$mounted" == true ]]; then
    hdiutil detach "$mountpoint"
    mounted=false
fi
(cd "$stage" && shasum -a 256 "$artifact" > "$artifact.sha256")
if [[ "$format" == dmg ]]; then
    python3 "$repo/scripts/privacy/guard.py" dmg "$stage/$artifact" --sha256-file "$stage/$artifact.sha256"
fi
mv -- "$stage/$artifact" "$archive"
mv -- "$stage/$artifact.sha256" "$checksum"
print -r -- "$archive"
