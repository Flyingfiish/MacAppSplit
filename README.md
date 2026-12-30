<img src="Resources/AppIcon.png" width="100" alt="MacAppSplit">

# MacAppSplit

[Русский](README.ru.md) · [Builds](https://github.com/Flyingfiish/MacAppSplit/actions/workflows/macos.yml) · [Security model](SECURITY.md) · [Manual verification in Russian](docs/VERIFY.ru.md)

Choose which Mac apps connect directly while you use an exit node in the official Tailscale client. Keep your existing Headscale login, control server, exit node, DNS and Tailscale menu. MacAppSplit reads local status and never asks for a Headscale key.

**Experimental, for macOS 15+ on Apple Silicon.** The app requires administrator access for each session. It is ad hoc signed, without an Apple Developer ID or notarization. Verify your build and test your own traffic before relying on it.

## Get started

1. Install Tailscale with its CLI, connect to your network and select an online exit node. The supported setup uses a Tailscale IPv4 address in `100.64.0.0/10` and an active Wi-Fi or Ethernet interface.
2. Build from the reviewed source below, or get the `MacAppSplit-arm64` artifact for a successful GitHub Actions run. Copy **MacAppSplit.app** into **/Applications**.
3. Choose apps for direct access. Click **Enable** and approve the macOS session prompt. Check the addresses seen by your own server with two browsers.
4. Close the window to keep the menu bar control. **Stop** or quit with ⌘Q to return routing to macOS and Tailscale.

## After sleep

Starting with 0.1.1, a running session rebuilds its tunnel a few seconds after wake, even with the window closed. It keeps your app selection and original exit node. Allow time for Wi-Fi and Tailscale to reconnect. Existing connections may break.

If exceptions are enabled but connections still fail, choose **Restore Connection** in the MacAppSplit menu bar item. If captured traffic is blocked, open the window to check the reason and restore the original exit in Tailscale. Start a new session to use a different exit.

To update, stop the session, quit with ⌘Q and replace the app in /Applications. Your selection is preserved.

## Build locally

Use a current Xcode installation with Swift 6 and Python 3. No account or signing key is needed to build locally.

```sh
git clone https://github.com/Flyingfiish/MacAppSplit.git
cd MacAppSplit
./scripts/check.sh
./scripts/package.sh
```

The first build downloads a pinned Go toolchain, the sing-box source and required Go modules into `.build-tools/`. It verifies their checksums, then compiles the engine offline. See [rebuilding the engine](docs/ENGINE.md). The output is an arm64 DMG and checksum under `dist/`. After copying the app to Applications, run `./scripts/verify-app.sh` from the reviewed checkout for an offline integrity check. The app has no updater. Install a reviewed newer build manually.

## Privacy and limits

- No remote checks, analytics, updater, donation feed, imported profiles, connection journal, external DNS servers or TCP control port. The app remembers selected paths and bundle IDs in user preferences.
- A session-only helper runs an independently verified sing-box executable. No login item, launch daemon or sudoers entry is installed. While active, a local Tailscale status query runs every few seconds. Forwarded traffic and Tailscale itself still use the network.
- The default for captured public traffic is the current device’s Tailscale interface. A direct rule requires a selected bundle path and the session user’s UID. Missing process information keeps traffic on the exit. Helpers outside the bundle, including shared WebKit processes, may use the exit.
- Loss or change of the selected exit blocks captured traffic after detection. **There is no system-wide kill switch.** Existing connections, more specific routes, tunnel restarts, crashes and network changes can bypass that protection. DNS, private networks and the tailnet stay under system routing. Use tailnet ACLs for access restrictions.

Independent fork of [Splitroute](https://github.com/Tolib-N8/Splitroute) 1.10.0. [MIT license](LICENSE) · [Third-party notices and corresponding source](THIRD_PARTY_NOTICES.md)
