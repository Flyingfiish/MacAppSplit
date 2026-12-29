#!/bin/bash
# Build and offline verification helpers. Sourcing this file performs no I/O.
set -euo pipefail

version=1.14.12
revision=68c269c0f816ab3740a29f8531ba544e56694506
source_sha=2684f51119544bca7a5a71d3b9aff12eca1b776b4681a18626d24557a8cd14b1
cache="$PWD/.build-tools"

verify_file() {
    local file="$1" expected="$2" actual
    actual=$(shasum -a 256 "$file" | cut -d ' ' -f 1)
    if [[ "$actual" != "$expected" ]]; then
        echo "Checksum mismatch for $file" >&2
        return 1
    fi
}

fetch_verified() {
    local url="$1" file="$2" expected="$3" temp
    mkdir -p "$cache"
    if [[ ! -f "$file" ]]; then
        temp=$(mktemp "$cache/download.XXXXXXXX")
        curl -q --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
            --connect-timeout 15 --max-time 240 --retry 3 "$url" -o "$temp"
        verify_file "$temp" "$expected"
        mv "$temp" "$file"
    fi
    verify_file "$file" "$expected"
}

engine_checksums() {
    local platform="$1"
    case "$platform" in
        darwin-arm64)
            archive_sha=3adef96d98ba1801b4f6af092a43f98d72bfffd773ce5b8a1e1f3b6f055c5e82
            engine_sha=031dab3f8884f668a74c3117e94f5dc1af01130ee6034b1a3a358fbc39e06345 ;;
        darwin-amd64)
            archive_sha=e98badddfa0b9fb19dd877dcf2c880cdd8c45974372abd4ef14b747643e6610b
            engine_sha=512056e38ded7237a169611d27a7c547cb46fdef450064800af0e782da820260 ;;
        linux-amd64)
            archive_sha=46c37c49897680f296d2af2b142ddc02fce6f9db139ffbf51b61389f6c22be2a
            engine_sha=e65b2468a3da341e2e12f0497014d3ce8456d512483f512f4e629721e61ebe0c ;;
        *) echo "Unsupported platform $platform" >&2; return 1 ;;
    esac
}

fetch_engine() {
    local base="sing-box-$version-$1" archive_sha engine_sha
    engine_checksums "$1"
    fetch_verified "https://github.com/SagerNet/sing-box/releases/download/v$version/$base.tar.gz" \
        "$cache/$base.tar.gz" "$archive_sha"
    engine="$cache/$base"
    tar -xOf "$cache/$base.tar.gz" "$base/sing-box" > "$engine"
    verify_file "$engine" "$engine_sha"
    chmod 755 "$engine"
}

fetch_source() {
    source_archive="$cache/sing-box-$version-source.tar.gz"
    fetch_verified "https://codeload.github.com/SagerNet/sing-box/tar.gz/$revision" "$source_archive" "$source_sha"
    tar -xOf "$source_archive" "sing-box-$revision/LICENSE" | cmp - Resources/licenses/sing-box-LICENSE.txt
}
