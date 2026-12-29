# Rebuild the bundled routing engine

MacAppSplit uses sing-box 1.14.12 as a separate program. Its source is unchanged. We build with Go 1.26.12, CGO disabled and only the `with_gvisor` build tag. The upstream prebuilt arm64 release has a macOS 26 deployment target. This build has a macOS 12 deployment target, so the complete app can target macOS 15.

The normal build in `scripts/deps.sh` verifies the Go and sing-box source archives, resolves only the packages needed for this target through the public Go proxy, and verifies module checksums. `scripts/engine-sources.py` collects the build inputs and license notices in a target-specific `vendor` tree. It includes the notices under each module directory. The compiler runs with the module proxy off. A successful build must match both the dependency archive and executable hashes pinned in the repository.

## Offline check on a Mac

Use a trusted installation of [Go 1.26.12](https://go.dev/dl/#go1.26.12). The two archives and build instructions are in `MacAppSplit.app/Contents/Resources/Source`. The output is a separate file in a new temporary directory. No administrator privileges, running VPN or network connection are required.

```sh
(
  set -eu
  src=/Applications/MacAppSplit.app/Contents/Resources/Source
  cd "$src"
  printf '%s  %s\n' 2684f51119544bca7a5a71d3b9aff12eca1b776b4681a18626d24557a8cd14b1 sing-box-1.14.12-source.tar.gz | shasum -a 256 -c -
  printf '%s  %s\n' 98c39acfd48f8b7be63803089c3d42843eb6de16b958073cc06aafeef9ee837d sing-box-1.14.12-darwin-arm64-vendor.tar | shasum -a 256 -c -
  work=$(mktemp -d)
  cd "$work"
  tar -xzf "$src/sing-box-1.14.12-source.tar.gz" --strip-components=1
  tar -xf "$src/sing-box-1.14.12-darwin-arm64-vendor.tar"
  unset GOARM64 GOAMD64 GODEBUG
  export GOENV=off GOWORK=off GOTOOLCHAIN=local GOPROXY=off GOFLAGS='' GOEXPERIMENT=''
  export GOOS=darwin GOARCH=arm64 CGO_ENABLED=0
  test "$(go env GOVERSION)" = go1.26.12
  go build -mod=vendor -buildvcs=false -trimpath -tags with_gvisor \
    -ldflags "-X github.com/sagernet/sing-box/constant.Version=1.14.12 -s -w -buildid=" \
    -o "$work/sing-box" ./cmd/sing-box
  cmp "$work/sing-box" "$src/../sing-box"
  shasum -a 256 "$work/sing-box"
)
```

The expected SHA-256 for the arm64 executable is `e87af1f59553ef36b1e13b3126b8c50419ce89bb7061926898467b2125506555`. This check covers the engine. A DMG can vary across builds due to filesystem metadata and signing. Compare against a separately reviewed checkout before trusting a downloaded app.
