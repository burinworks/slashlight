<div align="center">

<img src="docs/images/icon.png" alt="" width="128">

# Slashlight

**A keyboard-first launcher for macOS. Open-source, native, and built to be extended.**

Apps, files, windows on every Space, a calculator, snippets, clipboard history and real terminal tabs, all one shortcut away.

[![CI](https://github.com/burinworks/slashlight/actions/workflows/ci.yml/badge.svg)](https://github.com/burinworks/slashlight/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/burinworks/slashlight?include_prereleases&sort=semver)](https://github.com/burinworks/slashlight/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)

<img src="docs/images/home-dark.png" alt="Slashlight home screen: recently used extensions above the full list" width="720">

</div>

## Why Slashlight

- **Native and fast.** AppKit + SwiftUI, no Electron and no web views. The panel is built at launch and opens instantly.
- **Everything is an extension.** The built-ins use the same public `Extension` API you do. There is no private fast path.
- **Crash-proof plugins.** Third-party extensions run as separate processes speaking JSON over stdin/stdout, in any language.
- **Raycast-friendly.** Raycast [script commands](https://github.com/raycast/script-commands) run unchanged.
- **Yours.** MIT licensed, no account, no telemetry ([what goes over the network](PRIVACY.md)). Config is plain JSON in `~/Library/Application Support/Slashlight/`.

## Features

| | |
|---|---|
| <img src="docs/images/calculator.png" alt="Calculator converting 100 USD to EUR" width="420"> | **Calculator as you type.** Math (`(3+4)*2^3`, `15% of 80`), units (`5 km in mi`, `100 f to c`) and live currency rates (`100 usd to eur`). ↵ copies, ⌘↵ pastes. |
| <img src="docs/images/commands.png" alt="Command mode listing your commands, most recent first" width="420"> | **Command mode.** Type `/` for your commands, the one you ran last first: shell scripts, Raycast script commands, URLs with `{query}` quicklinks, Shortcuts, HTTP calls and AppleScript. |
| <img src="docs/images/emoji-dark.png" alt="Emoji picker grid" width="420"> | **Emoji & symbols.** A searchable grid with recents first, plus ⌘ ⌥ → © and friends. |
| <img src="docs/images/system-dark.png" alt="System commands" width="420"> | **System commands.** Lock, sleep, restart, empty trash, eject disks, toggle dark mode, quit all apps. |
| <img src="docs/images/insights-dark.png" alt="Usage Insights dashboard" width="420"> | **Usage Insights.** `/insights` shows what you use most, when you're busiest, your streak and how fast you get from opening the panel to an action. The data stays on your Mac. |
| <img src="docs/images/onboarding-dark.png" alt="Welcome tour showing a mock search for 5 km in mi" width="420"> | **Welcome tour.** On first launch, six short steps set your hotkey (with help freeing ⌘Space from Spotlight), show what you can type and where extensions live, and offer the two optional permissions. |

Also built in:

- **Window switcher** (⌥Tab). Thumbnails of every window on every Space and display, including minimized windows and hidden apps.
- **Window layouts.** Halves, thirds, quarters, center and maximize on ⌃⌥ + arrow keys and letters.
- **Terminal tabs.** `> npm run dev` opens a real terminal inside the panel. It keeps running when you go back to search, and a tab strip shows which tasks are busy, idle or failed.
- **Clipboard history, snippets** (multi-line, with `{clipboard}` `{date}` `{time}` placeholders), **file search** and **web search fallback**.
- **Settings window.** Every hotkey in one place (global, in Slashlight, per extension), light/dark theme, launch at login, per-extension on/off switches and permission status.

The [user guide](docs/user-guide.md) has every key and command.

## Install

### Download

1. Download `Slashlight-vX.Y.Z.dmg` from [Releases](https://github.com/burinworks/slashlight/releases), open it and drag Slashlight to Applications.
2. The app is not notarized by Apple, so clear the quarantine flag once:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Slashlight.app
   ```
3. Open it and press **⌥Space**. The app lives in the menu bar.
4. Grant **Accessibility** (window layouts, paste) and **Screen Recording** (window thumbnails) from Settings (⌘,) → Permissions.

### Updates

Slashlight updates itself with [Sparkle](https://sparkle-project.org). It checks every time it starts and every 8 hours while it runs, and sends a notification when a new version is found; click the notification to install it. **Check for Updates…** is in the menu bar menu and in Settings → General, next to these switches:

- **Automatically check for updates** turns the background checks off; **Check for Updates…** still works.
- **Allow notifications** (its own section, also offered in the welcome tour) turns Slashlight's notifications off. With checks on and notifications off, updates still download and install quietly.
- **Automatically install updates** downloads updates in the background and installs them when you quit.
- **Join the beta program** also offers beta builds (marked Pre-release on the Releases page). Leaving the beta keeps your current build until a newer stable version ships.

Updates are signed with an EdDSA key, so Sparkle installs only builds made by this project's release workflow. Sparkle clears the quarantine flag on the new version, so you don't repeat step 2. Every release is signed with the same certificate, so your Accessibility and Screen Recording grants carry over.

### Build from source

You need macOS 14+ and Swift 5.9+ (Xcode or just the Command Line Tools).

```bash
git clone https://github.com/burinworks/slashlight.git && cd slashlight
scripts/dev-signing-identity.sh       # once: a local signing identity so permissions survive rebuilds
scripts/build-app.sh --install-example
open build/Slashlight.app
```

`scripts/make-dmg.sh` packs the built app into the same disk image the releases use.

`scripts/test.sh` runs the tests.

## Write an extension

Subclass `Extension`, return sections of items, and give each item actions. ↵ runs the first action, ⌘↵ the second, and ⌘K lists all of them.

```swift
import SlashlightSDK

final class Hello: Extension {
    override var manifest: Manifest { Manifest(id: "hello", title: "Hello", icon: .symbol("hand.wave")) }
    override var triggers: [Trigger] { [.commands, .command("hello")] }

    override func search(_ query: Query) async throws -> [Section] {
        [Section("Hello", [
            Item(id: "greet", title: "Hello, \(query.text)!", icon: .symbol("hand.wave"),
                 primary: Action("Say Hello") { .hud("Hello!") },
                 secondary: Action("Paste") { .paste("Hello!") }),
        ])]
    }
}

ExtensionRunner.run { Hello() }
```

Drop the binary and a `manifest.json` into `~/Library/Application Support/Slashlight/Extensions/hello/`, then choose Settings → Extensions → Reload. Extensions can open their own screens: lists, grids with Tab filters, and live streaming output.

### Extension Store

Type `/store` to browse community extensions. Each one shows what it may access before you install it, installs with ↵, and asks for permission on its first run. Every extension in the store is built from source in [burinworks/slashlight-extensions](https://github.com/burinworks/slashlight-extensions) after review; the app checks the catalog's signature and each download's SHA-256. Updates never install on their own: the Store and Settings → Extensions show **Update**.

- [Writing extensions](docs/writing-extensions.md): a step-by-step guide
- [Extension protocol](docs/extension-protocol.md): the JSON wire format, for Python, Node, Go or Rust extensions
- An agent skill that teaches your coding agent to build extensions: `npx skills add burinworks/slashlight --skill slashlight-extensions`
- [Examples/HelloExtension](Examples/HelloExtension): a complete working example

## How it works

```
┌──────────────── Slashlight.app ────────────────┐
│ Panel (SwiftUI)  ←→  PaletteModel  ←→  Host    │
│                          │                     │
│          ┌───────────────┼────────────────┐    │
│      built-ins      ExternalExtension  hotkeys │
│   (in-process)          │ JSON lines           │
└─────────────────────────┼──────────────────────┘
                          ▼
              your-extension (any language)
```

Read [Architecture](docs/architecture.md) for the module layout, the search pipeline and the threading model.

## Roadmap

- [ ] Signed and notarized releases, plus a Homebrew cask
- [ ] Terminal tabs that survive a restart
- [x] Global hotkeys and permissions for external extensions
- [x] Extension Store: browse and install community extensions from a signed catalog
- [ ] AI command: ask a model about the selection or clipboard

Have an idea? [Open a feature request](https://github.com/burinworks/slashlight/issues/new/choose).

## Contributing

Pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md). It covers setup, tests, the snapshot tool for UI changes, and the code style. Please follow the [Code of Conduct](CODE_OF_CONDUCT.md), and report security issues as described in [SECURITY.md](SECURITY.md).

## Acknowledgements

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) by Miguel de Icaza powers the terminal tabs.
- [Sparkle](https://sparkle-project.org) delivers updates.
- [Raycast](https://www.raycast.com) set the bar for launchers and defined the script-command format Slashlight supports.
- Currency rates: [Rates By Exchange Rate API](https://www.exchangerate-api.com).

The full license texts of what ships inside the app are in [Resources/ThirdPartyNotices.txt](Resources/ThirdPartyNotices.txt) and in Settings → About → Acknowledgements.

Slashlight is not affiliated with Raycast Technologies Ltd or Apple Inc. Raycast is a trademark of Raycast Technologies Ltd. Apple, macOS and Spotlight are trademarks of Apple Inc.

## License

[MIT](LICENSE) © 2026 Alexander Ikonnikov. Provided as is, without warranty. Feedback: [alex@burinworks.com](mailto:alex@burinworks.com).
