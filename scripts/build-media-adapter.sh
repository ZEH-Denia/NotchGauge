#!/bin/zsh

set -euo pipefail

if [[ $# != 1 || ! -d "$1/Contents/Resources" ]]; then
    print -u2 "Usage: $0 <NotchGauge.app>"
    exit 2
fi

app="${1:A}"
repo="${0:A:h:h}"
cmake="${CMAKE:-cmake}"
revision=ca788dc4375c50433e64c7891a8002eda2018a3d
archive_sha=bccf5d8b06592c55385f804e9a55b36d45feffdc801f7e4733f40a9e571d3e26
cache="$repo/.build/mediaremote-adapter-$revision"
archive="$cache/source.tar.gz"
source_dir="$cache/mediaremote-adapter-$revision"
build_dir="$cache/build"
framework="$build_dir/MediaRemoteAdapter.framework"

mkdir -p "$cache"
if [[ ! -f "$archive" ]]; then
    download="$(mktemp "$cache/download.XXXXXX")"
    trap '[[ -z "${download:-}" ]] || rm -- "$download"' EXIT
    curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location \
        "https://codeload.github.com/ungive/mediaremote-adapter/tar.gz/$revision" \
        --output "$download"
    print -r -- "$archive_sha  $download" | shasum -a 256 -c -
    mv -- "$download" "$archive"
    download=""
fi

print -r -- "$archive_sha  $archive" | shasum -a 256 -c -
tar -xzf "$archive" -C "$cache"
"$cmake" -S "$source_dir" -B "$build_dir" -G "Unix Makefiles" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
"$cmake" --build "$build_dir" --target MediaRemoteAdapter --parallel

architectures="$(/usr/bin/lipo -archs "$framework/Versions/A/MediaRemoteAdapter")"
[[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]]
mkdir -p "$app/Contents/Frameworks"
/usr/bin/ditto "$framework" "$app/Contents/Frameworks/MediaRemoteAdapter.framework"
install -m 0644 "$source_dir/bin/mediaremote-adapter.pl" "$app/Contents/Resources/mediaremote-adapter.pl"
install -m 0644 "$source_dir/LICENSE" "$app/Contents/Resources/MediaRemoteAdapter-LICENSE.txt"
