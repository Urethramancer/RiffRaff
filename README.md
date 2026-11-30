# Riff-Raff

Riff-Raff is a keyboard-first launcher for macOS, inspired by Alfred and built with Swift, SwiftUI and AppKit. Find apps and files, run your own workflows, and use system and developer tools from a single search field.

![Riff-Raff's workflow browser with Run Workflow and Preview Workflow actions](docs/screenshots/workflows.png)

## Get started

Summon Riff-Raff with **⌥ Space**, then type an app or filename. Use the arrow keys to select a result, **Return** to open it, or **Tab** to move to the sidebar. **Escape** backs out of the current view or dismisses the launcher.

| Type | What you can do |
| --- | --- |
| `/`, `~` or `./` | Browse a directory, with Tab to complete paths. |
| `cb` | Search clipboard history. |
| `!command` | Run a shell command and read its output in the drawer. |
| `@` | Browse built-in commands. Try `@recent`, `@process` or `@help`. |
| `example.org` or `http://example.org` | Press **Return** to open the address in your default browser, or select another installed browser in the results. |
| `brave latest` | Press **Return** to search the web when there is no strong local match. **⌘↩** searches with the default engine. |
| `d brave latest` | Press **Return** to search DuckDuckGo with the `d` keyword. |

Drag search engines into order under **Settings → Keywords**. The top engine handles general web searches. Engines with **Show in Sidebar** enabled get **⌘1–⌘9** in that order.

Press **↑** from an empty launcher to recall your last submitted search or command, or use **⌥↑** while typing. **↓** moves towards your current input. The session history limit starts at 50 entries and is adjustable under **Settings → Search**.

To use **F4** as the global hotkey, open **Settings → General → Global Hotkey**, click the current shortcut, and press **F4**. If Alfred still uses F4, clear its binding or quit Alfred first.

## What you can do

- **Find and open** apps, aliases, files, folders and installed Steam games. Steam games share a result with their indexed app bundle, and frequently used targets move up the results.
- **Act on a selection** with Quick Look, Reveal in Finder, Copy Path, Open in Terminal or an alternate app. Use the sidebar to hide or quit running apps and stop tracked shell jobs.
- **Set up reusable workflows** for folders, files or keywords. Chain shell, app, URL and clipboard steps, then preview the steps before running them.
- **Use built-in tools** for processes, history, network diagnostics, macOS controls, text and file conversions, Git worktrees, SSH and local manual pages.

| Colour formats | HTTP response preview |
| --- | --- |
| ![A blue swatch and separately copyable HEX, RGB and HSL values](docs/screenshots/colour.png) | ![An HTTP status and JSON response with Body and Headers tabs](docs/screenshots/http-preview.png) |

See the [command reference](docs/Commands.md) for syntax, context shortcuts and examples.

## Settings

Press **⌘,** for General, Search, Keywords, Commands, Workflows and Shell settings. Settings are saved to `~/Library/Application Support/RiffRaff/config.json`. Use `@reload` to apply edits made outside the app.

Clipboard history skips concealed and transient items. Toggle excluded paths in search with **⌘.**

## Build, test and capture screenshots

Riff-Raff requires macOS 26 or later. Build the Release app with Xcode. The build uses Git tags for the marketing version and the commit count for the build number.

```sh
./build.sh
xcodebuild -project RiffRaff.xcodeproj -scheme RiffRaff -configuration Debug test
```

Regenerate the images from the actual launcher views using sample workflows, a colour value and a sample HTTP response. The capture renders the launcher directly, so it can run without recording the desktop or making an HTTP request.

```sh
./Scripts/screenshots.sh
```

## Licence

Riff-Raff is released under the [MIT licence](LICENSE).
