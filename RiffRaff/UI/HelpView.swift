import SwiftUI

/// Interactive user guide window explaining Riff-Raff's features, prefixes, and shortcuts.
struct HelpView: View {
	let configStore: ConfigStore

	private var scale: CGFloat {
		configStore.config.uiScaleFactor
	}
	private enum Topic: String, CaseIterable, Identifiable {
		case overview = "Getting Started"
		case search = "Search & Apps"
		case sidebar = "Micro-Sidebar"
		case paths = "Paths & Builds"
		case shell = "Shell Commands (!)"
		case internalCommands = "Internal Commands (@)"
		case keywordsAndWorkflows = "Keywords & Workflows"
		case textAndFiles = "Text & File Tools"

		var id: String { rawValue }

		var icon: String {
			switch self {
			case .overview: return "sparkles"
			case .search: return "magnifyingglass"
			case .sidebar: return "sidebar.right"
			case .paths: return "folder"
			case .shell: return "terminal.fill"
			case .internalCommands: return "at"
			case .keywordsAndWorkflows: return "flowchart"
			case .textAndFiles: return "wrench.and.screwdriver"
			}
		}
	}

	@State private var selectedTopic: Topic = .overview

	var body: some View {
		HSplitView {
			List(Topic.allCases, selection: $selectedTopic) { topic in
				Label(topic.rawValue, systemImage: topic.icon)
					.font(.system(size: 13 * scale))
					.tag(topic)
			}
			.listStyle(.sidebar)
			.frame(minWidth: 185 * scale, maxWidth: 220 * scale)

			ScrollView {
				VStack(alignment: .leading, spacing: 18 * scale) {
					topicContent(for: selectedTopic)
				}
				.padding(24 * scale)
				.frame(maxWidth: .infinity, alignment: .leading)
			}
		}
		.frame(minWidth: 680, minHeight: 460)
	}

	@ViewBuilder
	private func topicContent(for topic: Topic) -> some View {
		switch topic {
		case .overview:
			topicHeader("Getting Started with Riff-Raff", subtitle: "Keyboard-first macOS launcher, path browser, and command runner.")
			helpCard("Core Shortcuts") {
				shortcutRow("⌥ Space", "Show or hide Riff-Raff from anywhere. Settings → General also accepts a function key on its own.")
				shortcutRow("↑ / ↓", "Move selection through results or sidebar actions")
				shortcutRow("↩", "Run the primary action for the selected item")
				shortcutRow("Tab / →", "Focus the micro-sidebar (or complete paths / ! commands)")
				shortcutRow("←", "Return focus from the micro-sidebar to the results list")
				shortcutRow("⌘ 1 – ⌘ 9", "Trigger numbered micro-sidebar actions directly")
				shortcutRow("⌘ ,", "Open Riff-Raff Settings")
				shortcutRow("⌘ ↩", "Search with the default engine. Return uses a strong local match when available.")
				shortcutRow("↑ from an empty launcher / ⌥↑", "Recall submitted searches and commands. Press ↓ to move forward.")
				shortcutRow("Esc", "Cancel an inline confirmation, close output, restore the original shell filter, or dismiss Riff-Raff")
			}
			helpCard("Quick Prefixes") {
				shortcutRow("/  ~  ./  ../", "Browse directories and run project build commands")
				shortcutRow("!command", "Run a shell command in the transient output drawer")
				shortcutRow("@command", "Run internal Riff-Raff commands (@help, @quit)")
				shortcutRow("cb", "Search persistent clipboard history")
				shortcutRow("=expr / expr=", "Inline calculator with percentages (e.g. 5% of 105, 2500 - 12%, 20% off 150); press = to fill the result")
				shortcutRow("days since …", "Date calculations in plain English (e.g. weeks since 12th of April, days since June 2 2023) or via @days / @weeks / @baktun")
			}

		case .search:
			topicHeader("Searching Apps, Files & Games", subtitle: "Exact and prefix matches first, with frequency and recency within each match class.")
			helpCard("Web Addresses") {
				bullet("Type an HTTP or HTTPS address, or a domain such as example.org. Press Return for the default browser or select another browser from the results.")
			}
			helpCard("Applications & Aliases") {
				bullet("Type any part of an app name or common alias (such as vsc for Visual Studio Code).")
				bullet("Selected running apps show available ⌘Q (Quit), ⌘H (Hide), and ⌘K (Force Quit) actions. Quit confirmations follow Settings → General.")
				bullet("Add extra application folders (such as Unity editors) in Settings → Search.")
			}
			helpCard("Files, Steam & Path Exclusions") {
				bullet("Queries of 2 or more characters also query Spotlight for matching files and folders.")
				bullet("Steam games launch through Steam. A game and its indexed app bundle share one result, and the bundle’s aliases can still find it.")
				bullet("Noisy build folders (DerivedData, Build/Products, .xcodeproj) are hidden by default. Press ⌘. inside the launcher to toggle visibility.")
			}

		case .sidebar:
			topicHeader("Micro-Sidebar & File Actions", subtitle: "Inspect alternative openers, previews, and folder actions without leaving the keyboard.")
			helpCard("Navigation") {
				bullet("Press Tab (or → at the end of the search box) to move focus into the right-hand micro-sidebar.")
				bullet("Use ↑ / ↓ and ↩ to trigger an action, or press ⌘1–⌘9 directly from the search bar.")
			}
			helpCard("Direct File & Folder Shortcuts") {
				shortcutRow("⌘ R", "Reveal selected file or folder in Finder")
				shortcutRow("⌘ C", "Copy full path (or calculator result / expanded URL)")
				shortcutRow("⌘ T", "Open folder (or parent folder) in Terminal.app")
				shortcutRow("⌘ Y", "Preview selected file with Quick Look")
			}

		case .paths:
			topicHeader("Path Browsing & Directory Commands", subtitle: "Navigate the filesystem and run marker-matched project builds.")
			helpCard("Browsing") {
				bullet("Start a query with /, ~, ./, or ../ to enter Path Mode.")
				bullet("Press Tab to complete the selected path or longest common prefix.")
				bullet("Press ⌘↑ to jump up one directory level.")
			}
			helpCard("Project Directory Commands") {
				bullet("The sidebar shows matching commands with their working directory, destination, and evidence above the folder summary.")
				bullet("Built-in presets match Go (go.mod), Swift (Package.swift), Meh (mehkfile / *.meh / *.mod), Creo (fiat), Cargo, Make, NPM, and Git.")
				bullet("In Settings → Commands, match case-insensitive folder names and visible child-file extensions alongside existing markers. Each populated group must match.")
			}

		case .shell:
			topicHeader("Shell Commands (!)", subtitle: "Run ad-hoc shell commands in a transient output window.")
			helpCard("Running Commands") {
				bullet("Start your query with ! followed by any shell command, such as !ls -la or !git status.")
				bullet("Highlight a directory and press ! to run there. Escape closes any open drawer, then restores the original filter and selection.")
				bullet("Return runs in the output drawer. Run in Terminal.app uses the same working directory.")
				shortcutRow("⌘⇧F", "Use the front Finder window’s folder and keep the typed shell command. macOS asks for Finder Automation access on first use.")
			}
			helpCard("Tab Completion & Preferences") {
				bullet("Type ! (or a partial command name such as !gi) and press Tab before typing arguments to complete executables from PATH.")
				bullet("Settings → Shell controls the default working directory and PATH directories. Completion can use full PATH, prefer non-system tools, or hide system suggestions for prefixes under three characters. Exact executable names remain eligible.")
			}

		case .internalCommands:
			topicHeader("Internal Commands (@)", subtitle: "Built-in commands for controlling Riff-Raff directly from the search bar.")
			helpCard("Available Commands") {
				shortcutRow("@help", "Open this Riff-Raff Help window")
				shortcutRow("@reload", "Reload config and refresh services")
				shortcutRow("@reindex", "Refresh Spotlight app discovery, configured app folders, and the Steam library")
				shortcutRow("@recent [launches|shell] [filter]", "Browse history, newest first. Return on a shell entry puts its executable in the search field for editing.")
				shortcutRow("@frequent [launches|shell] [filter]", "Browse the same history by number of uses, with the newest use first when counts tie.")
				shortcutRow("@workflow [filter]", "Find keyword workflows by name or keyword. Press Return to run or choose Preview Workflow in the sidebar.")
				shortcutRow("@sleep", "Put the Mac to sleep")
				shortcutRow("@uptime", "Show the Mac’s startup time and time since startup")
				shortcutRow("@prefs [tab]", "Open General, Search, Keywords, Commands, Workflows, or Shell")
				shortcutRow("@procs [apps|jobs|tracked] [filter]", "Find running apps and shell jobs by name or PID. Tracked shows apps started by Riff-Raff and its shell jobs. Return stops a selected job.")
				shortcutRow("@process [filter]", "Inspect system processes by name, PID or executable path. Copy the PID, path or details from the sidebar.")
				shortcutRow("@hide-others", "Hide visible regular apps and keep the previously frontmost app")
				shortcutRow("@kill-all", "Review live apps started by Riff-Raff, then press Return to force quit")
				shortcutRow("@quit", "Quit Riff-Raff immediately")
			}
			helpCard("Date & Time Calculations") {
				shortcutRow("@seconds / @minutes", "Seconds or minutes since, until, or between times/dates (e.g. @minutes since 13:30 in Berlin)")
				shortcutRow("@hours <time/date>", "Hours since, until, or between times/dates (e.g. @hours since 12:00 UTC, @hours until xmas)")
				shortcutRow("@days <date>", "Days since, until, or between dates (e.g. @days until xmas, @days since 21st September)")
				shortcutRow("@weeks <date>", "Weeks since, until, or between dates (e.g. @weeks since 12th of April)")
				shortcutRow("@months / @years", "Calendar months or years since, until, or between dates")
				shortcutRow("@cent / @mill", "Centuries (@centuries) or millennia (@millennia) since, until, or between dates")
				shortcutRow("@kin … @pictun", "Mayan Long Count: @kin (1d), @uinal/@winal (20d), @tun (360d), @katun (7,200d), @baktun (144,000d), @pictun (2,880,000d)")
				bullet("Supports natural queries without @ (e.g. days until xmas, hours since 12:00 UTC), named holidays, and timezone/city suffixes (UTC, CET, Berlin, in New York, Tokyo).")
				bullet("Holiday dates follow your Holiday Calendar setting in Settings → Search (auto-detected from region, currency, and timezone) and can be overridden inline: e.g. scandinavian xmas, english xmas, orthodox easter, xmas (nordic), or thanksgiving in canada.")
			}
			helpCard("Network Diagnostics") {
				shortcutRow("@network [filter]", "List interfaces, state, and IPv4 and IPv6 addresses")
				shortcutRow("@ip", "Show local addresses. Choose Public IP via ipify to make a separate request.")
				shortcutRow("@dns <host-or-IP>", "Resolve a host or look up an IP address in reverse")
				shortcutRow("@dig <name> [type]", "Query A, AAAA, MX, TXT, CNAME, NS, SOA, SRV, CAA or PTR records and TTLs. Defaults to A.")
				shortcutRow("@whois <IP>", "Show bounded registration information from the macOS WHOIS client")
				shortcutRow("@ping <host-or-IP>", "Send four probes to one destination")
				shortcutRow("@ports [filter]", "List visible local TCP listeners and UDP bindings. Select Inspect Process to see the owner.")
				shortcutRow("@cert <host[:port]>", "Inspect a peer certificate chain and macOS trust. Defaults to port 443.")
				shortcutRow("@http [GET|HEAD] <URL>", "Preview the first HTTP(S) response with separate Body and Headers tabs")
				bullet("Press Return to run a diagnostic and Escape to cancel it.")
				bullet("Use Preview HTTP Response in the sidebar for a keyword link or HTTP(S) clipboard entry.")
			}
			helpCard("macOS Controls and Health") {
				shortcutRow("@disk [filter]", "List volume capacity, free space and mount paths")
				shortcutRow("@memory", "Show physical, wired and compressed memory, the latest pressure event and the largest processes by resident memory")
				shortcutRow("@battery", "Show power source, charge, charging state, estimated runtime and available battery health or cycle count")
				shortcutRow("@eject [filter]", "Select a removable or ejectable volume, then confirm the ejection")
				shortcutRow("@displays [filter]", "Preview a mode. Choose Keep within 15 seconds or press Escape to restore the previous mode. Use Displays Settings for mirrored configurations.")
				shortcutRow("@audio [input|output] [filter]", "Select the default input or output device")
				shortcutRow("@lock, @desktop, @hidden", "Run the corresponding Shortcut mapped in General Settings")
				shortcutRow("@dark, @light, @focus [name|off]", "Run the corresponding appearance or Focus Shortcut")
				bullet("Set Shortcut names in Settings → General → macOS Shortcuts.")
				bullet("@hidden activates Finder and needs a front Finder window. macOS may prompt for Finder Automation access on first use. Finder determines whether the visibility change affects other windows.")
			}
			helpCard("Developer Tools") {
				shortcutRow("@git [status|diff|log|branches] [path]", "Inspect the nearest worktree. A bare command selects status in the configured shell directory.")
				shortcutRow("⌘⇧G", "Inspect the worktree for a selected app, file or folder. Escape returns to that result after closing the drawer.")
				shortcutRow("@ssh [destination]", "Connect to a selected SSH alias or [user@]host[:port] in Terminal. Omit the destination to browse Riff-Raff’s SSH history.")
				shortcutRow("@which <executable>", "Find the first match in the configured PATH. Copy its path or reveal it in Finder.")
				shortcutRow("@man [section] <page>", "Read and copy a local manual page in the output drawer.")
			}

		case .keywordsAndWorkflows:
			topicHeader("Keywords, Clipboard & Workflows", subtitle: "Automate web searches, shell templates, and multi-step pipelines.")
			helpCard("Keywords & Clipboard") {
				bullet("Built-in keywords include g (Google), d (DuckDuckGo), you (YouTube), gh (GitHub) and sh (Shell Command).")
				bullet("URL keyword shortcuts fetch and cache each site’s favicon automatically, falling back to the browser app icon and retrying periodically if unavailable.")
				bullet("Set the URL, query portion and browser in Settings → Keywords. Drag engines to reorder them. The first engine is the default, and Show in Sidebar adds it to the numbered search actions.")
				bullet("Type cb (or your configured clipboard keyword) to filter recent clipboard history; concealed password-manager entries are skipped.")
			}
			helpCard("Multi-Step Workflows") {
				bullet("Chain Shell Command, Open URL, Launch App, Copy to Clipboard, and Reveal in Finder steps in Settings → Workflows.")
				shortcutRow("⌘⇧W", "Find workflows for the selected file or folder. Type to filter the list, or press Escape to return to the original search.")
				bullet("Use {path}, {dir}, {name}, {query}, and {prev} (most recent in-app shell output). Preview Workflow in the sidebar shows resolved steps and marks pending output.")
				bullet("Shell steps may specify a working directory and in-app timeout. Terminal steps advance on hand-off acceptance.")
				bullet("A failure stops the workflow unless the step enables Continue after failure. The final status still reports the failure.")
			}
		case .textAndFiles:
			topicHeader("Text & File Tools", subtitle: "Press Return to run the selected tool.")
			helpCard("Text") {
				shortcutRow("@uuid", "Generate and copy a UUID, then replace the command with it")
				shortcutRow("@urlencode [decode] [text]", "Encode or decode a URL component. Spaces encode as %20.")
				shortcutRow("@json [format|compact] [JSON]", "Indent JSON or remove extra whitespace")
				shortcutRow("@timestamp [value]", "Convert UNIX seconds to an ISO 8601 UTC time, or convert an ISO 8601 date and time or YYYY-MM-DD date to UNIX seconds")
				shortcutRow("@password [length|cN]", "Copy a concealed password. Defaults to 20 characters. Use c5 for five random words joined by hyphens.")
				shortcutRow("@color or @colour <value>", "Show a swatch and copy HEX, RGB or HSL separately")
				shortcutRow("@convert <value> <from> to <to>", "Convert temperature, length, mass, volume or speed")
				shortcutRow("@regex [icu|ere] <pattern>", "Test clipboard text and show matches and capture groups. Defaults to ICU.")
				bullet("With no typed input, URL, JSON, and timestamp tools use clipboard text.")
			}
			helpCard("Files") {
				shortcutRow("⌘⇧E", "Open File Tools for the selected file. Escape returns to the original search.")
				shortcutRow("@hash [sha256|sha512] <file>", "Copy a file hash. SHA-256 is the default.")
				shortcutRow("@base64 [encode|decode] <file>", "Encode a file to Base64 text or decode a Base64 file to text or binary data")
				shortcutRow("@diff <file>", "Open a unified diff against clipboard text. Also available in ⌘⇧E File Tools.")
				bullet("Relative file paths use the shell working directory. Conversion results are skipped by clipboard history.")
			}
		}
	}

	private func topicHeader(_ title: String, subtitle: String) -> some View {
		VStack(alignment: .leading, spacing: 4 * scale) {
			Text(title)
				.font(.system(size: 22 * scale, weight: .bold))
			Text(subtitle)
				.font(.system(size: 13 * scale))
				.foregroundStyle(.secondary)
		}
	}

	private func helpCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
		VStack(alignment: .leading, spacing: 8 * scale) {
			Text(title)
				.font(.system(size: 14 * scale, weight: .semibold))
			VStack(alignment: .leading, spacing: 6 * scale) {
				content()
			}
		}
		.padding(14 * scale)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(Color.primary.opacity(0.04))
		.clipShape(RoundedRectangle(cornerRadius: 10 * scale, style: .continuous))
	}

	private func shortcutRow(_ keys: String, _ description: String) -> some View {
		HStack(alignment: .top, spacing: 12 * scale) {
			Text(keys)
				.font(.system(size: 12 * scale, weight: .semibold, design: .monospaced))
				.padding(.horizontal, 8 * scale)
				.padding(.vertical, 3 * scale)
				.background(Color.accentColor.opacity(0.15))
				.foregroundStyle(Color.accentColor)
				.clipShape(RoundedRectangle(cornerRadius: 6 * scale, style: .continuous))
				.frame(minWidth: 110 * scale, alignment: .leading)

			Text(description)
				.font(.system(size: 13 * scale))
				.foregroundStyle(.primary)
		}
	}

	private func bullet(_ text: String) -> some View {
		HStack(alignment: .top, spacing: 8 * scale) {
			Text("•")
				.font(.system(size: 13 * scale))
				.foregroundStyle(.secondary)
			Text(text)
				.font(.system(size: 13 * scale))
		}
	}
}
