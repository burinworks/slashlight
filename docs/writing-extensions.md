# Writing extensions

An extension is a program that answers searches with results and runs actions on them. There are two ways to write one:

| | Swift + `SlashlightSDK` | Any language |
|---|---|---|
| Effort | Subclass `Extension`; the SDK handles the protocol | Read and write JSON lines yourself |
| Sub-screens and live output | `return .push(ListView(…))` | `push` outcome + `detail` messages |
| Example | [Examples/HelloExtension](../Examples/HelloExtension) | [Examples/PythonExtension](../Examples/PythonExtension) |

Both run as separate processes. If your extension crashes, Slashlight keeps working and relaunches it on the next query.

## Swift: from zero to `/hello`

1. Create a package that depends on Slashlight:

   ```swift
   // swift-tools-version:5.9
   import PackageDescription

   let package = Package(
       name: "Hello",
       platforms: [.macOS(.v14)],
       dependencies: [.package(url: "https://github.com/burinworks/slashlight.git", branch: "main")],
       targets: [.executableTarget(name: "hello", dependencies: [.product(name: "SlashlightSDK", package: "slashlight")])]
   )
   ```

2. Write `Sources/hello/main.swift`:

   ```swift
   import SlashlightSDK

   final class Hello: Extension {
       override var manifest: Manifest { Manifest(id: "hello", title: "Hello", icon: .symbol("hand.wave")) }
       override var triggers: [Trigger] { [.commands, .command("hello")] }

       override func search(_ query: Query) async throws -> [Section] {
           let greeting = "Hello, \(query.text.isEmpty ? "world" : query.text)!"
           return [Section("Hello", [
               Item(id: "greet", title: greeting, icon: .symbol("hand.wave"),
                    primary: Action("Say Hello") { .hud(greeting) },
                    secondary: Action("Paste") { .paste(greeting) }),
           ])]
       }
   }

   ExtensionRunner.run { Hello() }
   ```

3. Build and install:

   ```bash
   swift build -c release
   DEST=~/Library/Application\ Support/Slashlight/Extensions/hello
   mkdir -p "$DEST" && cp .build/release/hello "$DEST/"
   ```

4. Add `manifest.json` next to the binary:

   ```json
   { "id": "hello", "title": "Hello", "icon": "sf:hand.wave",
     "triggers": ["commands", "command:hello"], "exec": ["./hello"] }
   ```

   The extension runs in a sandbox. It can use its own folder and `context.supportDirectory`; the network, other folders, running programs and opening apps need a `permissions` block ([extension-permissions.md](extension-permissions.md)):

   ```json
   "permissions": { "network": ["api.example.com"], "files": { "read": ["~/Documents/Notes"] } }
   ```

   The `default` trigger needs `"defaultSearch": true`.

5. In Slashlight: Settings → Extensions → Reload, then type `/` to see its commands, or `hello` to open it.

## Concepts

### Triggers: where your results appear

| Swift | manifest | Your `search` is called |
|---|---|---|
| `.defaultSearch` | `default` | On plain typing (keep it fast, under 50 ms) |
| `.commands` | `commands` | In `/` mode |
| `.command("x")` | `command:x` | Never: `x` is another name your extension is found by. Typing a name and pressing ↵ shows your root screen |
| `.prefix("!")` | `prefix:!` | When the text starts with `!`; you own the bar |

`query.mode` tells you which one fired: `.default`, `.command`, `.prefix(p)` or `.scoped`. In scoped mode the user is on your own screen.

An extension that only adds results to the search, like the calculator, returns `nil` from `rootView()`: it has no screen and is not listed on the home screen.

### Recent

`Manifest(recents:)` (manifest key `recents`) decides what the home screen's Recent section shows after the user used your extension:

| Swift | manifest | Recent shows |
|---|---|---|
| `.actions` | `actions` | The items the user ran. Use it when each item is a command ("Left Half", "/my-ip") |
| `.wholeExtension` | `extension` | Your extension (the default). Use it when items are content, like clipboard entries |
| `.hidden` | `none` | Nothing |

With `.actions`, the host rebuilds each recent item when the panel opens by calling `recentItem(id:title:)`. The default searches your extension for the title and picks the item with that id; override it when titles change.

### Items and actions

- `primary` runs on ↵.
- `secondary` runs on ⌘↵.
- `more:` lists extra actions under ⌘K; give them a `shortcut:` such as `Shortcut("c", [.command, .shift])`.
- `accessories:` decorate the right side of the row: `.pill("New", .green)`, `.text("3 KB")` or `.keycap(Shortcut("n", .command))`.

### Outcomes

An action returns what happens next:

| Outcome | Use it for |
|---|---|
| `.close` | You did the thing; get out of the way |
| `.stay` | You changed data; show the updated results |
| `.hud("Saved")` | Close the panel and confirm with a toast |
| `.paste(text)` | Close the panel and paste into the app the user came from |
| `.push(ListView(…))` | Drill into a sub-screen |
| `.pop` | Back one screen |

### Sub-screens

A `ListView` is a screen with its own search closure:

```swift
ListView(title: "Pick a Wave", icon: .symbol("square.grid.3x3"), placeholder: "Filter…",
         layout: .grid(columns: 3), filters: ["All", "Hands", "Water"]) { query in
    // query.filter is the Tab filter the user picked
    [Section("Waves", items(matching: query.text, filter: query.filter))]
}
```

For live output, pass a `DetailModel` and update `detail.text` and `detail.isRunning` from a `Task`. The SDK streams every change to the panel.

### Hotkeys

Offer actions the user can run with a key. They show in Settings → Hotkeys, where the user can change or clear the key:

```swift
override var hotkeys: [HotkeyAction] {
    [HotkeyAction(id: "paste-new", title: "Paste a new UUID", scope: .global, default: Shortcut("u", [.control, .option])) { _ in
        .paste(UUID().uuidString)
    }]
}
```

`.global` works anywhere on the Mac while Slashlight runs and needs ⌘, ⌥ or ⌃. `.local` works only while your extension is open in the panel. A global action's `.push` opens the panel on that screen; `.close`, `.stay` and `.pop` do nothing. An external extension also lists its hotkeys in `manifest.json` ([extension-protocol.md](extension-protocol.md#hotkeys)).

### Storage

`context.storage(.persistent)` keeps values across restarts; `.ephemeral` keeps them in memory only:

```swift
context.storage(.persistent).set(favorites, forKey: "favorites")
let favorites = context.storage(.persistent).value([String].self, forKey: "favorites") ?? []
```

`context.supportDirectory` is a private folder for anything bigger.

## API reference

The contract of each public SDK symbol. Xcode shows no Quick Help for them; this section is the source.

### `Extension`

The base class of every extension, built-in or external. It returns data (sections of items with actions) and the host draws it, so every extension looks and handles keys the same way.

| Member | Contract |
|---|---|
| `manifest` | Id, title, icon and `recents` mode. |
| `triggers` | Where results appear; see [Triggers](#triggers-where-your-results-appear). |
| `permissions` | macOS permissions the extension needs. The host asks only when the extension is used. |
| `hotkeys` | Actions the user can run with a key. Each is listed in Settings → Hotkeys, where the user can record another key or clear it. Every extension with a screen also gets an "Open ‹title›" slot there, with no key by default. |
| `activate(context:)` | Called each time the panel opens. Reload anything cached, then call `context.refresh()` if the visible results changed. Return quickly: start slow work in a `Task`. |
| `search(_:)` | Results for the query. Called on every keystroke; the previous call is cancelled, so long work checks `Task.isCancelled` or debounces with `try await Task.sleep`. |
| `rootView()` | The screen shown when the user opens the extension by name or from the home list. Defaults to a searchable list backed by `search(_:)` with `query.mode == .scoped`. Return `nil` for an inline-only extension (the calculator). |
| `recentItem(id:title:)` | Rebuilds an item the user ran before for the home screen's Recent section (`manifest.recents == .actions`). The default searches for `title` and picks the item with this `id`. |

`Manifest.recents` (`RecentsMode`): `.actions` records the items the user ran ("Left Half", "/my-ip", Safari), for extensions whose items are commands. `.wholeExtension` records the extension itself (Clipboard History), for extensions whose items are content. `.hidden` records nothing.

`Trigger`: `.defaultSearch` adds results to the plain search. `.prefix(">")` takes over the bar when the text starts with the prefix, and `search` gets the rest with `mode == .prefix`. `.command("switch")` is another name the extension is found by in search; extensions open by name, since `/` lists commands only. `.commands` adds items to `/` command mode, and `search` gets the text after `/` with `mode == .command`.

`HotkeyAction.Scope`: `.global` works anywhere on the Mac while Slashlight runs, panel open or not, and the key needs ⌘, ⌥ or ⌃. `.local` works while the extension is open in the panel.

### `ExtensionContext`

| Member | Contract |
|---|---|
| `frontmostApplication` | The app that was in front before the panel opened: the target for window and paste actions. |
| `refresh()` | Re-runs the current search. Call it when your data changed while the panel is open. |

### Models

- `Item.actions`: `actions[0]` runs on ↵, `actions[1]` on ⌘↵, and all are listed under ⌘K.
- `Action.shortcut`: an extra key. It must include ⌘, ⌃ or ⌥ so it doesn't clash with typing; ↵ and ⌘↵ go to the first two actions automatically.
- `Outcome.paste(text)`: hides the panel, puts the text on the clipboard and presses ⌘V in the frontmost app.
- `Shortcut` key: a single lowercase character, or one of `return`, `tab`, `space`, `delete`, `escape`, `left`, `right`, `up`, `down`.
- `ListView.filters`: Tab cycles through them; the active one arrives as `query.filter`.
- `Fuzzy.score`: shared by every extension so ranking feels the same everywhere. Higher is better, `nil` means no match, and an empty query matches everything with score 0.

### `ExtensionRunner` (SlashlightSDK)

Runs an `Extension` as its own process: JSON requests on stdin, one JSON reply per line on stdout. Call `ExtensionRunner.run { MyExtension() }` from `main.swift`; it never returns, and the process exits when the host closes stdin. Log with `ExtensionRunner.log`, never `print`, because stdout carries the protocol.

The runner keeps screens returned as `Outcome.push` until the host sends `dispose` for them. Extensions can't open the pasteboard themselves: the host writes it. Detail text is sent as appends when the new text extends what the host already has.

`WireProtocol` mirrors [extension-protocol.md](extension-protocol.md), which specifies every message.

## Any other language

Read one JSON object per line on stdin and write one per line on stdout. Logs go to stderr. A minimal loop:

```python
for line in sys.stdin:
    req = json.loads(line)
    if req["type"] == "hello":
        reply({"type": "hello", "id": req["id"], "version": 2})
    elif req["type"] == "search":
        reply({"type": "results", "id": req["id"], "sections": [...]})
    elif req["type"] == "run":
        reply({"type": "outcome", "id": req["id"], "outcome": {"type": "hud", "value": "Done"}})
```

[Examples/PythonExtension](../Examples/PythonExtension) is a complete UUID generator in about 50 lines with no dependencies. Every message is specified in [extension-protocol.md](extension-protocol.md).

## Tips

- **Be fast in default search.** It runs on every keystroke. Cache, and do slow work in `activate(context:)`.
- **Make ids stable.** `run` requests name the item by `id`, so an id must still mean the same item after a refresh.
- **Test without the app.** Pipe requests in:
  ```bash
  (printf '%s\n' '{"type":"hello","id":1}' '{"type":"search","id":2,"query":"x","mode":"scoped"}'; sleep 1) | ./your-extension
  ```
  Keep the `sleep`: an SDK extension exits as soon as stdin closes, so without it the process quits before it answers.
- **Share it.** Open a PR that adds your extension's folder to `extensions/` in the [catalog repo](https://github.com/burinworks/slashlight-extensions): its source, `manifest.json` and a `catalog.json` with `version`, `author` and `build`. [CONTRIBUTING](https://github.com/burinworks/slashlight-extensions/blob/main/CONTRIBUTING.md) explains the layout and the review rules. CI builds it from source, and after review it shows up in `/store`. Check it locally first with `swift run slashlight-catalog lint <folder>` and `swift run slashlight-catalog build <folder> <out>` from this repo.
