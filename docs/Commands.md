# Riff-Raff command reference

Type `@` in the launcher to browse built-in commands. Press Return on a result to run its primary action.

## Search and result shortcuts

| Shortcut or input | Action |
| --- | --- |
| `⌘1`–`⌘9` | Run the numbered sidebar action. |
| `⌘Y`, `⌘R`, `⌘C`, `⌘T` | Quick Look, Reveal in Finder, Copy Path or Open in Terminal. |
| `⌘↑` | Browse the parent directory in path mode. |
| `24 * 17`, `5% of 105` or `2500 - 12%` | Evaluate an arithmetic or percentage expression. Press `=` to place the result in the search bar, or Return / `⌘C` to copy. |
| `days since 21st September` or `weeks since 12th of April` | Calculate elapsed or remaining time from natural-language dates. Press `=` to fill the number, or Return / `⌘C` to copy. |

Path browsing shows live summaries of file types. Settings → Keywords lets you add shortcuts for web searches, shell commands and apps. Search ranks exact and prefix matches first, then uses frequency and recency within each match class.

## Web search and keywords

Type a web address such as `http://example.org`, `https://example.org` or `example.org` to open it directly. Bare domains use HTTPS. The main results list starts with the default browser, followed by the other installed browsers that handle the address. Use **↑** and **↓** to choose a browser and **Return** to open it.

Type search terms and press **Return**. Exact, prefix and acronym matches for local apps, files and folders take precedence. Otherwise Return uses the top search engine. **⌘↩** uses that engine directly. Use **Settings → Search → Web Search** to turn off general web search.

In **Settings → Keywords**, add or edit a rule with **Action Kind → URL Template**. Enter a keyword using letters, the HTTP(S) URL, and the query portion that follows `?`. Use `{query}` for encoded terms or `{raw}` for literal text. Choose **System Default Browser** or an installed browser. Drag the engines into order. The first valid engine is the default. Enable **Show in Sidebar** on the engines you want to use with **⌘1–⌘9**.

URL keyword shortcuts automatically fetch and cache each site's favicon for display in the results list and sidebar. If a site icon cannot be fetched, Riff-Raff displays the configured (or default) browser app icon and retries periodically.

| Type | Keyword | URL | Query after `?` |
| --- | --- | --- | --- |
| `d brave latest` | `d` | `https://duckduckgo.com/` | `q={query}` |
| `you ferrets` | `you` | `https://www.youtube.com/results` | `search_query={query}` |

New configurations include both rules. On an existing configuration, add `you` if it is missing and select the browser you want for YouTube.

From an empty launcher, press **↑** to recall submitted searches and commands. Press **⌥↑** to start from a draft. Press **↓** or **⌥↓** to move forward and restore the draft. The **Search Input History** limit defaults to 50 under **Settings → Search**. Set it to 0 to turn recall off. History lasts until Riff-Raff quits.

## Shell and directory commands

Type `!command` to run in the configured shell directory. Highlight a directory in search or path results and press `!` to use that directory. Return runs in the output drawer, and the **Run in Terminal.app** sidebar action uses the same directory. Close the drawer with Escape, then press Escape again to restore the original filter and selection.

Press `⌘⇧F` to target the front Finder window’s folder while keeping the shell command you have typed. macOS asks for Finder Automation access on first use.

Directory commands appear near the top of the sidebar with their command, working directory, destination, and match evidence. In **Settings → Commands**, use `directoryNames` and `childFileExtensions` for case-insensitive folder names and visible files directly in the folder. Each populated group must match at least one value, alongside the rule’s existing marker conditions.

In **Settings → Shell**, **PATH Completion** defaults to **Full PATH**. Choose **Prefer Non-System Tools** to put other tools first, or **Hide System Tools for Short Prefixes** to hide system suggestions until you type three characters. Exact executable names are always eligible. System locations are `/bin`, `/sbin`, `/usr/bin`, and `/usr/sbin`. PATH order still determines which copy of a duplicate executable runs.

## Launcher commands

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

## Date and time calculations

Type plain-language date or time queries directly in the search bar, such as `days since 21st September`, `weeks since 12th of April`, `days until xmas`, `hours since 12:00 UTC`, `minutes since 13:30 in Berlin`, or `days between 2023-06-02 and 2026-12-15`. Named holidays and events (including `xmas`, `new year`, `easter`, `halloween`, `valentine's day`, `thanksgiving`, `midsummer`, `mother's day`, `father's day`, `winter solstice`, `midnight`, `noon`, weekdays and `unix epoch`) and timezone/city suffixes (`UTC`, `CET`, `UTC+2`, `Berlin`, `in New York`, `Tokyo`) are supported. Regional holiday dates follow the **Holiday Calendar** setting in **Settings → Search** (defaulting to automatic detection from macOS region, currency and timezone) and can be overridden on the fly with leading, trailing or parenthetical calendar modifiers (for example `scandinavian xmas`, `english xmas`, `orthodox easter`, `xmas (nordic)`, `xmas in norway`, `thanksgiving in canada`). Or use the `@` commands:

| Command | Action |
| --- | --- |
| `@seconds <time/date>` | Calculate seconds since, until or between times/dates (alias: `@sec`; e.g. `@seconds until new year`). |
| `@minutes <time/date>` | Calculate minutes since, until or between times/dates (alias: `@min`; e.g. `@minutes since 13:30 in Berlin`). |
| `@hours <time/date>` | Calculate hours since, until or between times/dates (e.g. `@hours since 12:00 UTC`, `@hours until xmas`). |
| `@days <date>` | Calculate days since, until or between dates (e.g. `@days until xmas`, `@days since 21st September`). |
| `@weeks <date>` | Calculate weeks since, until or between dates (e.g. `@weeks since 12th of April`). |
| `@months <date>` | Calculate calendar months since, until or between dates. |
| `@years <date>` | Calculate calendar years since, until or between dates. |
| `@cent <date>`, `@centuries <date>` | Calculate centuries since, until or between dates (e.g. `@cent 1900`). |
| `@mill <date>`, `@millennia <date>` | Calculate millennia since, until or between dates (e.g. `@mill 1000`). |
| `@kin`, `@uinal` (`@winal`), `@tun`, `@katun`, `@baktun`, `@pictun` | Calculate Mayan Long Count units (1, 20, 360, 7,200, 144,000 and 2,880,000 days) since, until or between dates. |

## Network diagnostics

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

## macOS controls and health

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

## Workflows

Run a keyword workflow with Return or find it with `@workflow [filter]`. For a file or folder, use the sidebar or press `⌘⇧W` to search workflows for the selected result. Escape restores the original search and selection. Use **Preview Workflow** in the sidebar to inspect the ordered steps, resolved values and shell directories, and failure policies. Values that depend on earlier shell output are marked as pending.

Shell steps support an optional `workingDirectory` relative to the workflow’s base directory, with support for `~`, and a positive `timeoutSeconds` for in-app execution. Steps stop the workflow on failure by default. Enable `continueOnError` to run subsequent steps and retain the failed final status. Terminal steps advance when macOS accepts the hand-off.

## Text and file tools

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

## Developer tools

| Command | Action |
| --- | --- |
| `@git [status\|diff\|log\|branches] [path]` | Inspect the nearest local worktree with Git. A bare command uses the configured shell directory and selects status. Use **Open Terminal** for other Git operations. |
| `@ssh [destination]` | Open the explicitly selected destination in Terminal with OpenSSH. Accepts an SSH alias or `[user@]host[:port]`. Without an argument, shows hosts and ports previously opened by Riff-Raff. |
| `@which <executable>` | Show the first executable in the configured PATH, with **Copy Path** and **Reveal in Finder** actions. |
| `@man [section] <page>` | Open a local manual page in the drawer and use **Copy** to copy the text. |

Press `⌘⇧G` on an app, file or folder to inspect its Git worktree. After closing the drawer, press Escape to return to the original result.
