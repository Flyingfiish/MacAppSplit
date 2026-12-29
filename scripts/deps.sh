#!/bin/bash
# Build and offline verification helpers. Sourcing this file performs no I/O.
set -euo pipefail

version=1.14.12
go_version=1.26.12
vendor_sha=98c39acfd48f8b7be63803089c3d42843eb6de16b958073cc06aafeef9ee837d
revision=68c269c0f816ab3740a29f8531ba544e56694506
source_sha=2684f51119544bca7a5a71d3b9aff12eca1b776b4681a18626d24557a8cd14b1
cache="$PWD/.build-tools"

verify_file() {
    local file="$1" expected="$2" actual
    actual=$(shasum -a 256 "$file" | cut -d ' ' -f 1)
    if [[ "$actual" != "$expected" ]]; then
        echo "Checksum mismatch for $file. Expected $expected, found $actual" >&2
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

fetch_source() {
    source_archive="$cache/sing-box-$version-source.tar.gz"
    fetch_verified "https://codeload.github.com/SagerNet/sing-box/tar.gz/$revision" "$source_archive" "$source_sha"
    tar -xOf "$source_archive" "sing-box-$revision/LICENSE" | cmp - Resources/licenses/sing-box-LICENSE.txt
}

# All three are built from the same source, Go version and routing feature set.
engine_checksums() {
    case "$1" in
        darwin-arm64) engine_sha=e87af1f59553ef36b1e13b3126b8c50419ce89bb7061926898467b2125506555 ;;
        darwin-amd64) engine_sha=57a23aa88c530c9cbced011022f85a851e83d885d968d964a31854e6898c07ae ;;
        linux-amd64)  engine_sha=7ada17a3c8cd097e6c2ec30369aa00d6158e696321a7631ae4be6bd78e742fc3 ;;
        *) echo "Unsupported engine target $1" >&2; return 1 ;;
    esac
}

build_engine() (
    local target="$1" root="$PWD" host go_sha toolchain stage
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64)
            host=darwin-arm64
            go_sha=8b4ad658d0e26c675a8ea1577dd19720e0abaa71d1b74745fb780e271889674d ;;
        Darwin-x86_64)
            host=darwin-amd64
            go_sha=2fe7122cfcb50fd1e41e804402900c9ff142bd00aa9e4ffaa0de4f0340b0b5e6 ;;
        Linux-x86_64)
            host=linux-amd64
            go_sha=625e6b3f7170876645a980a9c5813c1bba8b3182ba2d06f002b8dcbb599b9f1f ;;
        *) echo "Unsupported build host" >&2; exit 1 ;;
    esac
    toolchain="go$go_version.$host.tar.gz"
    fetch_verified "https://go.dev/dl/$toolchain" "$cache/$toolchain" "$go_sha"
    fetch_source
    stage=$(mktemp -d "$cache/engine.XXXXXXXX")
    trap 'rm -rf "$stage"' EXIT
    tar -xf "$cache/$toolchain" -C "$stage"
    tar -xf "$source_archive" -C "$stage"
    cd "$stage/sing-box-$revision"
    mkdir -p "$stage/home"
    unset GOROOT GOARM64 GOAMD64 GODEBUG
    export HOME="$stage/home" PATH="$stage/go/bin:$PATH" GOENV=off GOWORK=off GOTOOLCHAIN=local
    export GOPATH="$cache/gopath" GOMODCACHE="$cache/gopath/pkg/mod" GOCACHE="$cache/gocache"
    export GOOS="${target%-*}" GOARCH="${target#*-}" GOFLAGS='' GOEXPERIMENT='' CGO_ENABLED=0
    export GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org GOPRIVATE='' GONOSUMDB='' GONOPROXY=''
    [[ "$(go env GOVERSION)" == "go$go_version" ]]
    echo "Resolving pinned modules for $target"
    if [[ "$target" == darwin-arm64 ]]; then
        python3 "$root/scripts/engine-sources.py" "$stage/vendor.tar"
        verify_file "$stage/vendor.tar" "$vendor_sha"
    else
        python3 "$root/scripts/engine-sources.py"
    fi
    go mod verify
    echo "Compiling sing-box $version for $target offline"
    GOPROXY=off go build -mod=vendor -buildvcs=false -trimpath -tags with_gvisor \
        -ldflags "-X github.com/sagernet/sing-box/constant.Version=$version -s -w -buildid=" \
        -o "$stage/sing-box" ./cmd/sing-box
    verify_file "$stage/sing-box" "$engine_sha"
    if [[ "$target" == darwin-arm64 ]]; then
        mv -f "$stage/vendor.tar" "$vendor_archive"
    fi
    mv -f "$stage/sing-box" "$engine"
)

prepare_engine() {
    engine_checksums "$1"
    engine="$cache/sing-box-$version-$1-gvisor"
    vendor_archive="$cache/sing-box-$version-darwin-arm64-vendor.tar"
    if [[ ! -f "$engine" || ( "$1" == darwin-arm64 && ! -f "$vendor_archive" ) ]]; then
        build_engine "$1"
    fi
    verify_file "$engine" "$engine_sha"
    if [[ "$1" == darwin-arm64 ]]; then
        verify_file "$vendor_archive" "$vendor_sha"
    fi
}
