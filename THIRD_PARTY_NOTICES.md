# Third-party notices

MacAppSplit is an independent fork. No endorsement by Tailscale, Headscale, Splitroute or SagerNet is implied.

## Splitroute

MacAppSplit adapts the app catalog, Tailscale status parser, network selection, TUN configuration and JSON value type from [Splitroute 1.10.0](https://github.com/Tolib-N8/Splitroute/tree/65dd5192546c49bbb10a118b3511fa744cd00d7f). Copyright (c) 2026 Tolib-N8. The original MIT terms are in [LICENSE](LICENSE). The new MacAppSplit code is also distributed under those terms.

## sing-box

The macOS package contains an independent sing-box 1.14.12 command-line executable built from unmodified upstream sources with Go 1.26.12 and the `with_gvisor` tag. It runs as a separate process. MacAppSplit does not link to it. Its executable and source code remain under their own licenses. Copyright (C) 2022 by nekohasekai and contributors. See [the upstream notice](Resources/licenses/sing-box-LICENSE.txt) and the [GNU GPL version 3](Resources/licenses/GPL-3.0.txt). Upstream offers version 3 or later and includes an additional notice on naming and association.

- [Offline build instructions](docs/ENGINE.md) and [build recipe](scripts/deps.sh)
- [Upstream release](https://github.com/SagerNet/sing-box/releases/tag/v1.14.12)
- [Exact source tree and build scripts](https://github.com/SagerNet/sing-box/tree/68c269c0f816ab3740a29f8531ba544e56694506)
- [Source archive](https://codeload.github.com/SagerNet/sing-box/tar.gz/68c269c0f816ab3740a29f8531ba544e56694506)
- [Module dependencies](https://github.com/SagerNet/sing-box/blob/68c269c0f816ab3740a29f8531ba544e56694506/go.mod) and [checksums](https://github.com/SagerNet/sing-box/blob/68c269c0f816ab3740a29f8531ba544e56694506/go.sum)

MacAppSplit.app/Contents/Resources/Source includes the source archive, a vendor archive of the arm64 build inputs and dependency license notices, the build scripts and instructions. The license texts are in Contents/Resources/Licenses. Use Finder’s “Show Package Contents” to access them. The reference checksums for both archives and the compiled executable are in [scripts/deps.sh](scripts/deps.sh). The executable is stored as data in the bundle and only executed after verification in the session directory.

Tailscale, Headscale, Apple system frameworks and the Swift compiler are not redistributed here.
