#!/bin/zsh
set -euo pipefail

# Release packaging handles its own adapter and signing. Unsigned CI builds
# compile the targets without starting the application.
[[ "$CONFIGURATION" == Debug && "${CODE_SIGNING_ALLOWED:-YES}" != NO ]] || exit 0
app="$TARGET_BUILD_DIR/$WRAPPER_NAME"
if [[ -z "${CMAKE:-}" && ! -x "$(command -v cmake || true)" ]]; then
    for candidate in /opt/homebrew/opt/cmake/bin/cmake /opt/homebrew/bin/cmake /usr/local/bin/cmake /Applications/CMake.app/Contents/bin/cmake; do
        if [[ -x "$candidate" ]]; then export CMAKE="$candidate"; break; fi
    done
fi
"$SRCROOT/scripts/build-media-adapter.sh" "$app"
framework="$app/Contents/Frameworks/MediaRemoteAdapter.framework"
/usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" --timestamp=none "$framework"
/usr/bin/codesign --verify --strict "$framework"
/usr/bin/perl -c "$app/Contents/Resources/mediaremote-adapter.pl"
