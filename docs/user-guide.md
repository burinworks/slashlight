# User guide

## Welcome tour

The first time Slashlight starts, it opens a short tour instead of the panel:

1. **Welcome.**
2. **Pick your hotkey:** ⌘Space, ⌥Space (the default), ⌃Space or your own. ⌘Space belongs to Spotlight until you turn Spotlight's shortcut off in System Settings → Keyboard → Keyboard Shortcuts → Spotlight; the tour links there and picks ⌘Space up as soon as it is free.
3. **What you can type:** apps, the calculator, `/` commands and `>` terminal commands.
4. **Where extensions live:** the empty bar, `/` command mode and Settings → Extensions.
5. **Permissions:** Accessibility and Screen Recording, with live status. Both are optional.
6. **Done:** your hotkey, and a button that opens the panel.

Return moves forward and ← goes back. Closing the window ends the tour too; it does not come back by itself. To see it again, use **Show Welcome Tour** in the menu bar icon or in Settings → About. The tour follows Reduce Motion.

## What you can type

| Input | What happens |
|---|---|
| `claude` | Apps, files, a calculator answer, and any extension or command whose name matches (`switch window`, `left half`) |
| `/` | Command mode: your commands and script commands, the ones you used last first; then window layouts and other commands as you type (`/left-half`). Extensions open by name: type `clip` for Clipboard History |
| `> npm run dev` | Opens a terminal tab inside Slashlight and runs the command there |
| empty bar | Your 5 most recently used extensions, then every extension A–Z |

## Keys

Open Slashlight is set in Settings → General. Every other key is in Settings → Hotkeys, grouped by what it does: Slashlight, Open Extensions, Commands & Scripts, Windows, then any extension's own actions. An icon next to each says where it works:

- 🌐 **Global**: anywhere on your Mac while Slashlight runs (window layouts, and any "Open" or command slot you give a key, e.g. ⌥⌘V for Clipboard History).
- Slashlight's mark (a slash in a rounded square) **In Slashlight**: every screen of the panel (⌘K, ⌘E, ⌘,, ⌃⇥).
- 🧩 **In extension**: only while that extension is open.

Every key Slashlight uses is listed, including the terminal tab keys and the shortcuts of item actions such as Copy Path; only arrows, ↵, Tab, Esc and ⌘1…⌘9 are fixed. When a key clashes, **Use it here** takes it from the others. Click a key and press a new one; while recording, esc cancels and ⌫ removes the key. ↺ goes back to the default. Esc itself is always Back and can't be changed. A key used twice where both could fire is flagged in orange, as is a global key another app already took.

Some keys can't be recorded: the shortcuts macOS has turned on in System Settings → Keyboard → Keyboard Shortcuts (⌘Space for Spotlight, ⇧⌘4 for screenshots…), read from macOS itself, and keys every app uses (⌘C, ⌘V, ⌘Q, ⌘W, ⌘Tab…) as global keys. ⌘C ⌘V ⌘X ⌘A ⌘Z stay with the search field inside the panel too. The recorder says why it refused a key. Turn a macOS shortcut off in System Settings to use its key here.

| Key | Action |
|---|---|
| ⌥Space | Open / close |
| ↑ ↓, ⌃N ⌃P | Move the selection |
| ↵ / click | Primary action |
| ⌘↵ / ⌘-click | Secondary action |
| ⌘K | All actions of the selected item |
| ⌘Y | Show or hide the file preview beside the results |
| Esc | Back one screen; on the main search, close the panel |
| Tab / ⇧Tab | Cycle filters (by section type, or the screen's own filters) |
| ⌘1…⌘9 | Run the Nth result |
| ⌘E | Back to the extension list |
| ⌘, | Settings window (also in the menu bar icon) |
| ⌥Tab | Window switcher: hold ⌥, tap Tab to move, release to switch |
| ⌃⌥ ← → ↑ ↓ ↵ C ⌫ | Window layout: halves, maximize, center, restore |
| ⌃⌥ D F G / E T | Thirds / two-thirds |
| ⌃⌥ U I J K | Quarters |

## Built-in extensions

| Extension | ↵ | ⌘↵ |
|---|---|---|
| **All Apps**: Tab switches between recently opened, recently added and A–Z | Open | Show in Finder |
| **Files**: Spotlight index of your home folder; text, code and images preview beside the results | Open | Show in Finder |
| **Commands**: your `commands.json` and Raycast script commands from `script-commands/` | Run | Copy definition / Open script |
| **Clipboard History**: text with its formatting, images and files; Tab switches All / Text / Images / Files / Links | Copy and move to top | Paste |
| **Snippets**: stored on disk; multi-line editor where ⌘↵ saves | Copy | Paste |
| **Window Layout** | Apply to the focused window | — |
| **Switch Window** (⌥Tab): every Space and display | Switch | Show all of the app's windows |
| **Terminal** (`>`) | Run in a new tab | Open in Terminal.app |
| **Calculator**: answers as you type, inline only | Copy result | Paste result |
| **System** (`lock`, `sleep`…) | Run | — |
| **Emoji & Symbols** | Copy | Paste |
| **Usage Insights** (`/stats`): a dashboard of your own usage | Open | — |
| **Search the Web**: always the last result | Google | DuckDuckGo |

Open an extension by typing its name. The home screen's Recent section shows what you used last: the commands, window layouts, apps and system actions you ran, and the other extensions you opened.

Turn any extension except All Apps on or off in Settings → Extensions.

## Clipboard history

- Keeps text with all of its formatting, images and files, up to 300 entries. Copying an entry back pastes into Google Docs, Pages or Slack exactly as it was copied. ⌘⇧V pastes plain text.
- **Images** (Tab) shows large previews; ⌘O opens one in Preview.
- ⌘K on an entry shows what it holds next to its actions: the text, cut to fit; the image; or the copied file's contents.
- History is saved between launches, encrypted with a key in your login Keychain. Settings → General → Clipboard History turns this off, sets when entries are forgotten (1, 7 or 30 days, or never) and clears it.
- Copies from password managers (1Password, Bitwarden and others that mark them as concealed) are never recorded.

## Calculator

- **Math:** `+ - * / ^ %`, parentheses, `sqrt cbrt abs round floor ceil exp sin cos tan asin acos atan log ln log2`, plus `pi`, `e` and `tau`.
- **Percentages:** `15% of 80`, `200 + 10%`.
- **Units:** length, mass, temperature, volume, speed, time and data (`5 km in mi`, `100 f to c`, `2 gb to mb`).
- **Before you finish typing:** `12*(3+` already shows 36; `5 km` shows miles and `20 c` Fahrenheit without a target; `100 usd` shows your own currency.
- **Currencies:** ISO codes and `$ € £ ¥` (`$100 to eur`). Rates come from open.er-api.com and are cached for 12 hours.

## Terminal tabs

`> command` then ↵ opens a real terminal inside the panel and runs the command in your login shell. Colors, `vim`, `top` and `less` all work.
Tabs keep running when you go back to search or close the panel. Open tabs show as a strip at the bottom of the panel:

- **green dot:** a task is running, with its run time;
- **grey:** idle at the prompt;
- **red:** the last command exited with an error.

When a task that ran longer than 3 s finishes while you are elsewhere, you get a toast.

| Key (in a terminal tab) | Action |
|---|---|
| ⌘⌫ or ⌘[ | Back to search; the tab keeps running |
| Esc | At an idle prompt, back to search; while a program runs (vim, less), goes to that program |
| ⌘T / ⌘W | New tab / close tab |
| ⌃⇥, ⌃⇧⇥, ⌘1…⌘9 | Switch tabs. From search, ⌃⇥ jumps back to the last tab |
| ⌘C ⌘V ⌘K ⌘+ ⌘− | Copy, paste, clear, font size |

## Usage Insights

`/insights` opens a dashboard of how you use Slashlight:

- totals, plus the median time from opening the panel to running an action;
- your streak, actions per day and the busiest hours;
- top extensions and the items you open most;
- how often the first result was the right one, and keyboard versus mouse;
- short tips, for example extensions you haven't tried.

| Key | Action |
|---|---|
| Tab / ⇧Tab | 7 days, 30 days, all time |
| ↑ ↓ | Scroll |
| ⌘⇧⌫ twice | Delete all recorded usage |
| Esc | Back |

What is recorded:

- when the panel opens;
- for each action: the extension, the item's title, the action, the row's position, how many characters you had typed, the time since the panel opened, and whether you used the keyboard or the mouse.

Titles are not recorded for Clipboard History, Calculator, Files and web searches, because those titles are your own content. What you type in the search bar is stored only as its length, and as part of a terminal tab's title (`Run  npm run dev`) when you run a command. Events live in `usage/events.jsonl` and are deleted after a year. Turning Usage Insights off in Settings → Extensions stops recording.

## Your own commands

`~/Library/Application Support/Slashlight/commands/commands.json` is an array of commands:

```json
[
  { "name": "gh", "title": "Search GitHub", "type": "url", "run": "https://github.com/search?q={query}" },
  { "name": "deploy", "type": "shell", "run": "cd ~/code/site && ./deploy.sh {query}" },
  { "name": "focus", "type": "shortcut", "run": "Focus Mode" },
  { "name": "ping", "type": "http", "method": "POST", "run": "https://example.com/hook",
    "headers": { "Content-Type": "application/json" }, "body": "{\"text\":\"{query}\"}" },
  { "name": "mute", "type": "applescript", "run": "set volume output muted true", "hotkey": "ctrl+opt+m" }
]
```

Every command and script gets a global key slot in Settings → Hotkeys. `hotkey` sets its key here (a script uses `# @slashlight.hotkey ctrl+opt+m`), and Settings can change or remove it. **Set Hotkey…** (⌘K on a command, or ⇧⌘H) opens Settings on that command. A command that needs a search term opens the panel on `/name `, ready for it. A command's key shows on its row.

| `type` | `run` is |
|---|---|
| `shell` | A command for your login shell. `{query}` is shell-quoted |
| `url` | A URL. `{query}` is percent-encoded, so this makes a quicklink |
| `shortcut` | The name of a Shortcuts.app shortcut |
| `http` | A request URL; `method`, `headers` and `body` are optional |
| `applescript` | AppleScript source |

`{query}` is whatever you type after the command's name: `/gh slashlight`.

## Script commands

Put Raycast-style scripts in `~/Library/Application Support/Slashlight/script-commands/`. They are listed with your other commands: `/hello-world`. Slashlight reads the `@raycast.title`, `icon`, `mode` (`fullOutput`, `compact`, `silent`, `inline`), `argument1…3`, `packageName`, `currentDirectoryPath`, `needsConfirmation` and `refreshTime` headers. The scripts from [raycast/script-commands](https://github.com/raycast/script-commands) work unchanged, as long as they only need what a script gets by default.

Scripts run in a sandbox. By default a script can run other programs and use its own folder, a data folder (`$SLASHLIGHT_DATA_DIR`) and its own `$TMPDIR`. It **can't** use the network, read or change your files, open apps or websites, read the clipboard or the Keychain, or use Slashlight's Accessibility and Screen Recording access. Add header lines for what it needs:

```bash
# @slashlight.network any                     # or a host list: api.github.com, *.example.com
# @slashlight.files.read ~/Documents/Notes    # folders in your home folder, separated by spaces
# @slashlight.files.write ~/Projects/site     # write includes read
# @slashlight.open true                       # open apps, files and websites (`open`)
```

`~/Library`, `~/.ssh`, `~/.aws`, `~/.config/gh`, shell history and other secrets can't be granted; a script asking for them shows "Won't run" and why. Setuid programs such as `ps` and `sudo` don't run in the sandbox; use `pgrep` instead of `ps`. Host lists are accepted but not filtered yet: until the filtering proxy ships, any host list allows all hosts.

## Configuration files

Everything lives in `~/Library/Application Support/Slashlight/`:

| Path | Contents |
|---|---|
| `settings.json` | Hotkeys, theme, window-layout keys on/off, disabled extensions |
| `commands/commands.json` | Your `/commands` |
| `snippets/` | Snippets |
| `script-commands/` | Raycast-style scripts |
| `Extensions/<name>/` | External extensions (`manifest.json` + executable) |
| `recent-extensions.json` | Order of the Recent section |
| `usage/events.jsonl` | Usage Insights events (stays on this Mac) |

`settings.json` defaults:

```json
{
  "hotkey": "opt+space",
  "hotkeys": {},
  "windowManagementHotkeys": true,
  "appearance": "system",
  "disabledExtensions": []
}
```

## Permissions

| Permission | Used for | Without it |
|---|---|---|
| Accessibility | Window layouts, auto-paste, raising windows on other Spaces, Lock Screen | Switcher sees only the current Space; paste falls back to copy |
| Screen Recording | Window thumbnails in the switcher | App icons instead of thumbnails |
| Automation (asked on first use) | Commands that open Terminal.app or run AppleScript | That command fails with a message |

If you build from source, run `scripts/dev-signing-identity.sh` once. Otherwise every rebuild is signed differently and macOS forgets these grants.

## Which build is running

Release builds are **Slashlight** and live in the menu bar only; beta releases show a *Beta · build n* tag in the panel's footer. Test builds (**Slashlight Test**) and local builds (**Slashlight Dev**) also stay in the Dock with a TEST or DEV badge and show their tag in the footer. Each keeps its own settings and permissions. Settings → About shows the version, build number and channel.

## Uninstalling

Settings → About → **Uninstall**, or **Uninstall…** in the menu bar icon's menu: moves the app to the Trash, removes its permissions and login item, and, if you leave the box ticked, deletes its settings, clipboard history, snippets, scripts and extensions. Installing it again starts with the welcome tour. **Reset Welcome Tour** in Settings → About brings the tour back without reinstalling.

## Troubleshooting

- **No window thumbnails, or the switcher only shows the current Space:** grant Screen Recording and Accessibility in Settings → Permissions, then quit and reopen Slashlight.
- **⌥Space does nothing:** another app may own the shortcut. Record a new one in Settings → General.
- **A script says "Operation not permitted":** it touched something outside its sandbox. Add the `@slashlight.*` line it needs (see Script commands).
- **An external extension doesn't show up:** check that `manifest.json` is valid and `exec` is executable (`chmod +x`), then use Settings → Extensions → Reload. Extensions log to stderr, which Slashlight passes through: run `build/Slashlight.app/Contents/MacOS/Slashlight` from a terminal to see it.

## Known gaps

- Terminal tabs do not survive quitting Slashlight.
- External extensions cannot declare global hotkeys yet. Permissions are enforced but not shown to you before the first run yet.
- Releases are not notarized by Apple, so the first launch needs `xattr -dr com.apple.quarantine /Applications/Slashlight.app`.
