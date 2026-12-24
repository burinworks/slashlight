---
name: slashlight-extensions
description: Use when building, debugging or publishing an extension for Slashlight, the macOS launcher - a new command, default-search results, a prefix mode, a sub-screen, a hotkey, or a submission to the slashlight-extensions catalog repo and /store. Covers the Swift SlashlightSDK, the JSON-lines stdin/stdout protocol for Python, Node, Go or Rust, manifest.json, sandbox permissions, and symptoms such as an extension that does not appear, fails to load, times out, has no network, or shows no results.
license: MIT
---

# Building Slashlight extensions

A Slashlight extension is a separate process. The host starts it on first use, sends it one JSON object per line on stdin and reads one per line from stdout. The extension returns data (sections of items, each with actions) and the host draws it.

Source of truth: <https://github.com/burinworks/slashlight>. Read `docs/extension-protocol.md` there for every wire message, `docs/extension-permissions.md` for the sandbox, and `Examples/` for two complete extensions. Published extensions live in one shared repo, <https://github.com/burinworks/slashlight-extensions>; see [the catalog](#one-repo-for-all-extensions-the-catalog).

## Pick a route

| | Swift + `SlashlightSDK` | Any other language |
|---|---|---|
| You write | A subclass of `Extension` | A loop that reads and writes JSON lines |
| Sub-screens, live output | `return .push(ListView(…))` | `push` outcome plus `detail` messages |
| Needs | macOS 14, Swift 5.9 | Anything that reads stdin |

Use Swift when the extension needs sub-screens or streaming output. Use a script for a single list.

## What gets installed

One folder per extension in `~/Library/Application Support/Slashlight/Extensions/`:

```
Extensions/hello/
  manifest.json
  hello            # or extension.py, index.js …
```

```json
{ "id": "hello", "title": "Hello", "subtitle": "Greets people", "icon": "sf:hand.wave",
  "version": "1.0", "author": "You",
  "triggers": ["commands", "command:hello"], "exec": ["./hello"] }
```

- `id`, `title`, `triggers` and `exec` are required. A manifest that fails to decode or validate does not load.
- `exec` is the program and its arguments. A relative first entry resolves against the folder; the process also starts with the folder as its working directory. For a script: `["/usr/bin/env", "python3", "extension.py"]`.
- `icon` is `sf:<SF Symbol>`, `file:<path>` (Finder icon) or `text:<emoji>`.
- `recents` sets what the home screen's Recent section shows after use: `"extension"` (default), `"actions"` (the items the user ran) or `"none"`.
- After any change: Settings → Extensions → Reload Extensions. The first run shows the user a consent screen listing the permissions; nothing starts until they press ↵.

**The host reads identity, triggers, hotkeys and permissions from `manifest.json` only.** The `manifest` and `triggers` overrides in a Swift extension are not sent over the wire. Keep the two in step, and when a trigger does nothing, check the JSON file first.

## Permissions

The extension runs in a sandbox with a short environment (`PATH`, `HOME`, `TMPDIR`, a few locale variables). With no `permissions` block it can answer searches, read its own folder, write its data folder and nothing else. Declare what it needs, with a reason the user will read:

```json
"permissions": {
  "network": ["api.example.com"],
  "files": { "read": ["~/Documents/Notes"], "write": [] },
  "defaultSearch": false, "background": false, "subprocesses": false, "open": false
},
"why": { "network": "Fetches your notes from your account." }
```

| Key | Needed to |
|---|---|
| `network` | Reach the listed hosts (`*.example.com` allowed). `"any"` is shown to the user as high risk |
| `files.read`, `files.write` | Use exact folders under `~`. No wildcards, not `~` itself |
| `defaultSearch: true` | Use the `default` trigger. Without it the extension fails to load |
| `subprocesses: true` | Start any other program (`curl`, `git`, `pbcopy`) |
| `open: true` | Open apps, files and websites with `open` |
| `background: true` | Keep running while the panel is closed. Without it the process stops when the panel closes |

No key grants these: reading the clipboard, the Keychain, `~/.ssh` and other credential folders, other apps' data, keystrokes, the screen. To put text on the clipboard use `context.copy(text)` or the `copy` message; the host writes it. To paste, return the `paste` outcome.

Store data in `context.supportDirectory` (also `$SLASHLIGHT_DATA_DIR` and `supportDirectory` on every request). The extension's own folder is read-only to it.

## Triggers

| manifest | Swift | `search` is called | `query.mode` |
|---|---|---|---|
| `default` | `.defaultSearch` | On every keystroke of plain typing | `default` |
| `commands` | `.commands` | In `/` mode, with the text after `/` | `command` |
| `command:x` | `.command("x")` | Never. `x` is another name the extension is found by | |
| `prefix:!` | `.prefix("!")` | When the text starts with `!`, with the text after it | `prefix` |

The user opens an extension by typing its title or a `command:` name and pressing ↵, or with `/name`: in `/` mode, extensions whose first `command:` name starts with the typed word are listed first (exact name on top), then the items that extensions with the `commands` trigger return. An extension only shows up there if it has a root screen. Opening it shows that root screen, whose searches arrive with mode `scoped`.

The host does not filter for you. In `default` and `command` mode, return only items that match the text, or your rows show up for every query. `Fuzzy.score(query, title)` from the SDK returns `nil` for no match and ranks like the built-ins. In `scoped` mode an empty query should return your full list.

## Swift

`Package.swift`:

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

`Sources/hello/main.swift`:

```swift
import SlashlightSDK

final class Hello: Extension {
    override var manifest: Manifest { Manifest(id: "hello", title: "Hello", icon: .symbol("hand.wave")) }
    override var triggers: [Trigger] { [.commands, .command("hello")] }

    override func search(_ query: Query) async throws -> [Section] {
        // In `/` mode, only answer when the text looks like our name.
        guard query.mode == .scoped || Fuzzy.score(query.text, "hello") != nil else { return [] }
        let name = query.mode == .scoped ? query.text : ""
        let greeting = "Hello, \(name.isEmpty ? "world" : name)!"
        return [Section("Hello", [
            Item(id: "greet", title: greeting, icon: .symbol("hand.wave"),
                 accessories: [.pill("Example", .green)],
                 primary: Action("Say Hello") { .hud(greeting) },          // ↵
                 secondary: Action("Paste") { .paste(greeting) },          // ⌘↵
                 more: [Action("Copy", shortcut: Shortcut("c", [.command, .shift])) { [weak self] in
                     self?.context.copy(greeting)                          // ⌘K lists it
                     return .hud("Copied")
                 }]),
        ])]
    }
}

ExtensionRunner.run { Hello() }
```

Build and install:

```bash
swift build -c release
DEST=~/Library/Application\ Support/Slashlight/Extensions/hello
mkdir -p "$DEST" && cp .build/release/hello manifest.json "$DEST/"
```

### API in one table

| Need | Use |
|---|---|
| What happens after an action | Return `.close`, `.stay` (re-run search), `.hud("Saved")`, `.paste(text)`, `.push(ListView(…))` or `.pop` |
| Sub-screen | `ListView(title:icon:placeholder:layout:filters:detail:) { query in [Section] }`. `layout: .grid(columns: 3)`; `filters` cycle with Tab and arrive as `query.filter` |
| Live output | Pass `detail: DetailModel(text: "", isRunning: true)` to the `ListView`, then change `detail.text` and `detail.isRunning` from a `Task { @MainActor in … }` |
| Storage | `context.storage(.persistent).set(value, forKey:)` and `.value(T.self, forKey:)` for any `Codable`; `.ephemeral` is memory only; `context.supportDirectory` for files |
| Refresh cached data | `activate(context:)` runs each time the panel opens. Return fast: start slow work in a `Task`, then call `context.refresh()` |
| Hotkey | Override `hotkeys` with `HotkeyAction(id:title:scope:default:) { _ in outcome }` and list the same `id` under `"hotkeys"` in `manifest.json`. `.global` needs ⌘, ⌥ or ⌃; `.local` works while your screen is open |
| Results only, no screen | Return `nil` from `rootView()` |
| Clipboard | `context.copy(text)` |
| Logging | `ExtensionRunner.log("…")` |

### Limits out of process

`Icon.image` is sent as no icon; use `.symbol`, `.file` or `.text`. In prefix mode the SDK gives you `.prefix("")`, so match with `if case .prefix = query.mode`. A `local` hotkey pressed on a pushed screen reaches the extension without that screen's context.

## Any other language

Reply to three request types and ignore the rest:

```python
#!/usr/bin/env python3
import json, sys

def reply(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()                      # without the flush the host waits and times out

for line in sys.stdin:
    req = json.loads(line)
    kind, rid = req["type"], req.get("id")
    if kind == "hello":
        reply({"type": "hello", "id": rid, "version": 2})
    elif kind == "search":                  # req: query, mode, filter, supportDirectory
        text = req.get("query", "").strip() or "world"
        reply({"type": "results", "id": rid, "sections": [{"title": "Hello", "items": [{
            "id": text, "title": f"Hello, {text}!", "icon": "sf:hand.wave",
            "actions": [{"id": "say", "title": "Say Hello"}, {"id": "paste", "title": "Paste"}]}]}]})
    elif kind == "run":                     # req: itemId, actionId
        kind = "paste" if req["actionId"] == "paste" else "hud"
        reply({"type": "outcome", "id": rid, "outcome": {"type": kind, "value": f"Hello, {req['itemId']}!"}})
    elif kind == "shutdown":
        break
```

- Every reply echoes the request `id`. On failure reply `{"type":"error","id":…,"message":"…"}`.
- `actions[0]` runs on ↵, `actions[1]` on ⌘↵, all are listed under ⌘K. An extra `"shortcut":"cmd+shift+c"` must include cmd, ctrl or opt.
- `outcome.type` is `close`, `stay`, `pop`, `hud` (with `value`), `paste` (with `value`) or `push` (with `view`).
- Without an `id` you may send `{"type":"refresh"}`, `{"type":"hud","message":"Synced"}` or `{"type":"copy","text":"…"}` at any time. Do not shell out to `pbcopy`: the sandbox blocks it.
- A manifest hotkey arrives as `{"type":"hotkey","id":7,"actionId":"paste-new"}`; answer with an `outcome`.
- Sub-screens, `detail` streaming, `dispose` and the hotkey manifest format are in `docs/extension-protocol.md`.

## Test without the app

```bash
(printf '%s\n' '{"type":"hello","id":1}' '{"type":"search","id":2,"query":"x","mode":"scoped"}'; sleep 1) | ./hello
```

Each request should print exactly one JSON line. Keep the `sleep`: an SDK extension exits the moment stdin closes, so without it the process quits before it answers and prints nothing. Anything else on stdout is a bug. A piped run is not sandboxed, so it will not catch a missing permission; check network, file and subprocess use in the app.

## One repo for all extensions: the catalog

Every published extension lives in one repository, <https://github.com/burinworks/slashlight-extensions>, one folder each. Users browse and install from it inside the app with the Extension Store (`/store`). Nobody publishes a separate repo or a binary: CI builds each extension from the source in that repo, signs the catalog, and the app checks every download against its SHA-256 and permissions.

```
extensions/<id>/
  manifest.json   # "id" equals the folder name
  catalog.json    # {"version": "1.0.0", "author": "you", "owners": ["your-github-login"], "build": {…}}
  …source
```

- `<id>` is lowercase letters, digits, `-`, `_` and `.`, starts with a letter or digit, at most 64 characters.
- `catalog.json` stays in the repo; only `manifest.json` and the built files ship. `version` is `x.y.z`; optional `minAppVersion` is `x.y.z` too. `author` is the display name, at most 80 characters, on one line.

`build` is one of:

| `build` | Folder holds | `exec` |
|---|---|---|
| `{"kind": "swiftpm", "product": "hello"}` | A `Package.swift` whose executable product is `hello`. CI runs `swift build -c release --arch arm64 --arch x86_64 --product hello` and ships `manifest.json` plus that binary | `["./hello"]` |
| `{"kind": "files"}` | Scripts shipped as they are | The interpreter and the script |

### Owners

`owners` in `catalog.json` is a list of 1 to 10 GitHub logins: the only people besides a maintainer who may change the extension.

- **New extension:** the PR author must be in `owners`.
- **Update, rename or removal:** the PR must be opened by someone in `owners` on `main`, or by a maintainer. The list on `main` counts, not the one in the PR, so nobody can add themselves. To add a co-owner or hand the extension over, an owner opens a PR that edits `owners`.
- **No `owners` key:** only a maintainer can change the extension.
- The `Owners` check enforces this. It runs `main`'s copy of the workflow, so a PR can't change it. A maintainer still approves every merge, owners' updates included.

If someone asks you to change an extension they don't own, say so before writing the PR: it will fail the check. They can ask an owner to make the change, or to add them to `owners` first.

### Publishing

1. Fork the catalog repo and add `extensions/<id>/`, with your GitHub login in `owners`.
2. Check it from a checkout of `burinworks/slashlight`:

   ```bash
   swift run slashlight-catalog lint <path>/extensions/<id>
   ```

   ```bash
   swift run slashlight-catalog build <path>/extensions/<id> /tmp/out
   ```

   ```bash
   swift run slashlight-catalog pack /tmp/out/<id> /tmp/<id>.zip
   ```

   ```bash
   swift run slashlight-catalog validate /tmp/<id>.zip
   ```

3. Copy `/tmp/out/<id>` into `~/Library/Application Support/Slashlight/Extensions/` and try it in the app.
4. Open a PR and fill in the template's checklist. Two checks run: `Owners`, and `Check extensions` (lint, diff, build, pack, validate). CI posts the permission list and what changed since `main`, the SHA-256 and the size as a PR comment.
5. A maintainer reviews every line and squash-merges. CI then publishes the extension to the store.

### Rules that fail the check or the review

- **One extension per PR**, and nothing outside `extensions/<id>/`. Changes to the repo itself (`.github/`, `README.md`, `site/`) go in their own PR.
- **Any change inside the folder raises `version`** in `catalog.json` above the one on `main`, even a fix or an `owners` edit.
- **Only owners change an extension** (see [Owners](#owners)).
- **Every permission has a `why`**; `network: "any"` needs a strong reason.
- **Rejected content:**
  - compiled or bundled binaries, archives, build folders (`.build`, `.swiftpm`)
  - a file over 1 MB or a folder over 5 MB
  - a Swift dependency other than `burinworks/slashlight`, a binary target or a build plugin
  - minified or obfuscated code
  - telemetry or analytics
  - line breaks, invisible or direction-changing characters in `title`, `subtitle`, `author`, `why` texts and hotkey titles. Limits: title and author 80 characters, subtitle 200

The catalog's `CONTRIBUTING.md` is the authority; read it before opening the PR.

## Common mistakes

| Symptom | Cause | Fix |
|---|---|---|
| Extension is not in the list | `manifest.json` missing a required key, invalid JSON, not directly inside `Extensions/<folder>/`, or the `default` trigger without `"defaultSearch": true` | Fix the file, then Reload Extensions |
| Network call, file read or child process fails only inside the app | Sandbox: the permission is not declared | Add it to `permissions` with a `why`, reload, approve the consent screen |
| Extension shows a permission screen instead of results | First run, or an update that asks for more | Press ↵ to allow |
| "… timed out" | No reply within 5 s: stdout not flushed, reply missing the `id`, or slow work in `search` | Flush after every line; cache data and load it in a background task |
| "bad message" in the log, or results never arrive | Something other than protocol JSON on stdout (`print`, a debug line, a library banner) | Log to stderr; in Swift use `ExtensionRunner.log` |
| "unknown item or action" | The item `id` changed between `search` and `run`, or two items share an id | Derive ids from the data (a path, a UUID), never from the row index of a changing list |
| Rows appear for every query in `/` or default search | No filtering by `query.text` | Return `[]` unless the text matches |
| Typing feels slow everywhere | Slow `search` under the `default` trigger | Stay under 50 ms: filter an in-memory list. The host drops stale replies but your process still does the work |
| Trigger or title change has no effect | Edited the Swift overrides, not `manifest.json` | Edit the JSON, Reload Extensions |
| Works when piped, fails in the app | `exec` path wrong, binary not executable, a missing permission, or the script relies on your shell's environment | Use `./name` or an absolute path; `chmod +x`; declare permissions; read settings from storage, not environment variables |
