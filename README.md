# Riff-Raff

A fast, keyboard-first macOS launcher inspired by Alfred, built in Swift and SwiftUI.

## Features

- **Global Hotkey (`⌥ Space`)** — Summon Riff-Raff from anywhere. Set a key combination or a standalone function key such as `F4` in Settings → General.
- **Application & Alias Search** — Fuzzy-matches installed apps across standard and custom folders (such as Unity editors), including bundle aliases and acronyms. Exact and prefix matches come first, with frequency and recency helping order results within each match class.
- **Steam Library Discovery** — Automatically reads Steam `libraryfolders.vdf` and `appmanifest_*.acf` manifests so installed Steam games launch through Steam. Each game shares one result with its indexed app bundle, including searches by bundle alias.
- **Path Exclusions (`⌘.`)** — Hides noisy paths such as Xcode `DerivedData` and `Build/Products` debug builds by default; press `⌘.` inside the launcher to toggle visibility when needed.
- **LaunchServices Micro-Sidebar (`Tab` / `⌘1`–`⌘9`)** — Inspect alternative openers (`Open With`), Quick Look (`⌘Y`), Reveal in Finder (`⌘R`), Copy Path (`⌘C`), Move to Trash, and Open in Terminal (`⌘T`).
- **Running App & Command Tracking** — Shows a running indicator on active apps with **Quit**, **Hide**, and **Force Quit** actions, plus **Stop Command** for active Riff-Raff shell jobs.
- **Path Browsing & Live Directory Summaries** — Type `/`, `~`, or `./` to browse directories with `Tab` completion, `⌘↑` parent navigation, and live `UTType` media/file breakdowns.
- **Persistent Clipboard History (`cb`)** — Saves recent text copies to Application Support while skipping concealed/transient password-manager entries.
- **Directory Commands & Multi-Step Workflows** — Run marker-based project commands (`go.mod`, `Package.swift`, `fiat`, `.git`, etc.) or chain shell, app, URL, and clipboard steps in Settings → **Workflows**.
- **Keyword Shortcuts & Inline Calculator** — Configurable web/shell/app keywords (`g`, `d`, `gh`, `sh`), built-in system utilities, and an inline arithmetic evaluator (`24 * 17`, `= sqrt(81) + 1`).

## Building

Build a Release `.app` bundle using Git tags for the marketing version and commit count for the build number:

```bash
./build.sh
```

Run the unit test suite:

```bash
xcodebuild -project RiffRaff.xcodeproj -scheme RiffRaff -configuration Debug test
```

## Configuration

Configuration is stored in `~/Library/Application Support/RiffRaff/config.json` and can be edited via **Settings (`⌘,`)** across **General**, **Search**, **Keywords**, **Commands**, **Workflows**, and **Shell**.

### Shell and directory commands

Type `!command` to run in the configured shell directory. Highlight a directory in search or path results and press `!` to use that directory. Return runs in the output drawer, and the **Run in Terminal.app** sidebar action uses the same directory. Close the drawer with Escape, then press Escape again to restore the original filter and selection.

Press `⌘⇧F` to target the front Finder window’s folder while keeping the shell command you have typed. macOS asks for Finder Automation access on first use.

Directory commands appear near the top of the sidebar with their command, working directory, destination, and match evidence. In **Settings → Commands**, use `directoryNames` and `childFileExtensions` for case-insensitive folder names and visible files directly in the folder. Each populated group must match at least one value, alongside the rule’s existing marker conditions.

In **Settings → Shell**, **PATH Completion** defaults to **Full PATH**. Choose **Prefer Non-System Tools** to put other tools first, or **Hide System Tools for Short Prefixes** to hide system suggestions until you type three characters. Exact executable names are always eligible. System locations are `/bin`, `/sbin`, `/usr/bin`, and `/usr/sbin`. PATH order still determines which copy of a duplicate executable runs.

### Launcher commands

| Command | Action |
| --- | --- |
| `@reload` | Reload config and refresh services. The active config stays in use if the file cannot be read or decoded. |
| `@reindex` | Refresh Spotlight app discovery, configured app folders, and the Steam library. |
| `@recent [launches\|shell] [filter]` | Browse launch or shell history, newest first. Shell entries insert the executable for editing. |
| `@frequent [launches\|shell] [filter]` | Browse launch or shell history by use count, then by most recent use. |
| `@workflow [filter]` | Find and run keyword workflows by name or keyword. |
| `@sleep` | Put the Mac to sleep. |
| `@uptime` | Show the Mac’s startup time and time since startup. |
| `@prefs [tab]` | Open General, Search, Keywords, Commands, Workflows, or Shell. |
| `@procs [apps\|jobs\|tracked] [filter]` | List running apps and shell jobs with CPU, resident memory and elapsed time when available. Tracked shows apps and jobs started by Riff-Raff. Return stops a selected job. |
| `@process [filter]` | Inspect system processes by name, PID or path. The sidebar shows process details and lets you copy the PID, executable path or full details. |
| `@hide-others` | Hide visible regular apps while keeping the app that was frontmost when the launcher opened. |
| `@kill-all` | Review live apps started by Riff-Raff, then press Return again to force quit the listed instances. Escape cancels. |

Running apps show available shortcuts in the sidebar. `⌘H` hides, `⌘Q` requests a quit, and `⌘K` force quits. Quit confirmations follow the General settings. Riff-Raff reports when a request is accepted and when the app exits.

### Network diagnostics

| Command | Action |
| --- | --- |
| `@network [filter]` | List network interfaces, state, and IPv4 and IPv6 addresses. |
| `@ip` | Show local addresses. Select **Public IP via ipify** to send a separate request to ipify. |
| `@dns <host-or-IP>` | Resolve a host or look up the reverse DNS record for an IP. |
| `@dig <name> [type]` | Query the macOS DNS service for records and TTLs. Choose A, AAAA, MX, TXT, CNAME, NS, SOA, SRV, CAA or PTR. Defaults to A. |
| `@whois <IP>` | Show bounded IP registration output from the macOS WHOIS client. |
| `@ping <host-or-IP>` | Send four probes to one address and show latency and packet loss. |
| `@ports [filter]` | List visible local TCP listeners and UDP bindings. Select a binding to inspect its process. |
| `@cert <host[:port]>` | Show the peer certificate chain and macOS trust result. The default port is 443. |
| `@http [GET\|HEAD] <URL>` | Show the first HTTP(S) response in Body and Headers tabs. Defaults to GET, with a 10-second deadline and a 1 MiB body preview. |

Press Return on a diagnostic to run it. Press Escape to cancel a diagnostic in progress. Keyword links and HTTP(S) clipboard entries offer **Preview HTTP Response** in the sidebar.

### macOS controls and health

| Command | Action |
| --- | --- |
| `@disk [filter]` | Show mounted volumes, their mount paths, capacity and free space. |
| `@memory` | Show physical, wired and compressed memory, the latest pressure event and the five largest processes by resident memory. |
| `@battery` | Show power source, charge, charging state, estimated runtime or time to full, and available battery health and cycle count. |
| `@eject [filter]` | Select a removable or ejectable volume, then confirm to eject it. |
| `@displays [filter]` | Inspect current resolutions and preview other display modes. Choose **Keep** within 15 seconds to apply for this session. Escape restores the previous mode. |
| `@audio [input\|output] [filter]` | Select a default input or output. Defaults to output. |
| `@lock`, `@desktop`, `@hidden`, `@dark`, `@light`, `@focus [name\|off]` | Run an existing macOS Shortcut by its mapping in **Settings → General → macOS Shortcuts**. Unmapped commands open setup. |

For `@hidden`, Riff-Raff activates Finder and checks for a front Finder window before running the mapped Shortcut. The first check may prompt for Finder Automation access. Finder determines whether the visibility change also affects other windows.

### Workflows

Run a keyword workflow with Return or find it with `@workflow [filter]`. For a file or folder, use the sidebar or press `⌘⇧W` to search workflows for the selected result. Escape restores the original search and selection. Use **Preview Workflow** in the sidebar to inspect the ordered steps, resolved values and shell directories, and failure policies. Values that depend on earlier shell output are marked as pending.

Shell steps support an optional `workingDirectory` relative to the workflow’s base directory, with support for `~`, and a positive `timeoutSeconds` for in-app execution. Steps stop the workflow on failure by default. Enable `continueOnError` to run subsequent steps and retain the failed final status. Terminal steps advance when macOS accepts the hand-off.

### Text and file tools

Press Return to run a tool. Select a file in search results or the path browser and press `⌘⇧E` to find its hash, Base64 and diff actions. Close the output drawer and press Escape to return to that file. Relative paths in typed commands use the configured shell working directory.

| Command | Action |
| --- | --- |
| `@uuid` | Generate and copy a UUID, then replace the command with it. |
| `@hash [sha256\|sha512] <file>` | Copy a file hash. SHA-256 is the default. |
| `@base64 [encode\|decode] <file>` | Encode a file to Base64 text or decode it to UTF-8 text or raw clipboard data. |
| `@urlencode [decode] [text]` | Percent-encode a URL component or decode its percent escapes. |
| `@json [format\|compact] [JSON]` | Indent JSON or remove whitespace outside strings. |
| `@timestamp [value]` | Convert UNIX seconds to ISO 8601 UTC time, or convert an ISO 8601 timestamp or `YYYY-MM-DD` UTC date to UNIX seconds. |
| `@password [length\|cN]` | Copy a concealed, transient password. Defaults to 20 characters. Use `@password 12` for 12 characters or `@password c5` for five random dictionary words joined by hyphens. |
| `@color <value>`, `@colour <value>` | Inspect a colour swatch and copy HEX, RGB or HSL separately. |
| `@convert <value> <from> to <to>` | Convert temperature, length, mass, volume or speed. Try `@convert 100 km to miles`. |
| `@regex [icu\|ere] <pattern>` | Test the first 64 KiB of clipboard text and show up to 100 matches with capture groups. Defaults to ICU. |
| `@diff <file>` | Open a unified diff of a UTF-8 file and clipboard text. Each side can be up to 256 KiB and 2,000 lines. |

Omit the input to use clipboard text with URL, JSON, or timestamp conversions. Conversion results are skipped by Riff-Raff’s clipboard history.

### Developer tools

| Command | Action |
| --- | --- |
| `@git [status\|diff\|log\|branches] [path]` | Inspect the nearest local worktree with Git. A bare command uses the configured shell directory and selects status. Use **Open Terminal** for other Git operations. |
| `@ssh [destination]` | Open the explicitly selected destination in Terminal with OpenSSH. Accepts an SSH alias or `[user@]host[:port]`. Without an argument, shows hosts and ports previously opened by Riff-Raff. |
| `@which <executable>` | Show the first executable in the configured PATH, with **Copy Path** and **Reveal in Finder** actions. |
| `@man [section] <page>` | Open a local manual page in the drawer and use **Copy** to copy the text. |

Press `⌘⇧G` on an app, file or folder to inspect its Git worktree. After closing the drawer, press Escape to return to the original result.
