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
				shortcutRow("⌥ Space", "Show or hide Riff-Raff from anywhere (configurable in Settings → General)")
				shortcutRow("↑ / ↓", "Move selection through results or sidebar actions")
				shortcutRow("↩", "Run the primary action for the selected item")
				shortcutRow("Tab / →", "Focus the micro-sidebar (or complete paths / ! commands)")
				shortcutRow("←", "Return focus from the micro-sidebar to the results list")
				shortcutRow("⌘ 1 – ⌘ 9", "Trigger numbered micro-sidebar actions directly")
				shortcutRow("⌘ ,", "Open Riff-Raff Settings")
				shortcutRow("Esc", "Return from sidebar, close output drawer, or dismiss Riff-Raff")
			}
			helpCard("Quick Prefixes") {
				shortcutRow("/  ~  ./  ../", "Browse directories and run project build commands")
				shortcutRow("!command", "Run a shell command in the transient output drawer")
				shortcutRow("@command", "Run internal Riff-Raff commands (@help, @quit)")
				shortcutRow("cb", "Search persistent clipboard history")
				shortcutRow("=expr", "Inline calculator (e.g. 24 * 17 or = sqrt(81) + 1)")
			}

		case .search:
			topicHeader("Searching Apps, Files & Games", subtitle: "Instant fuzzy matching with usage-frequency ranking.")
			helpCard("Applications & Aliases") {
				bullet("Type any part of an app name or common alias (such as vsc for Visual Studio Code).")
				bullet("Apps already running show a status badge and include Hide, Quit, and Force Quit actions in the micro-sidebar.")
				bullet("Add extra application folders (such as Unity editors) in Settings → Search.")
			}
			helpCard("Files, Steam & Path Exclusions") {
				bullet("Queries of 2 or more characters also query Spotlight for matching files and folders.")
				bullet("Installed Steam games are discovered automatically and launch via steam://rungameid/….")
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
				bullet("Selecting a folder displays a live file/media summary card and matching build/run commands in the micro-sidebar.")
				bullet("Built-in presets match Go (go.mod), Swift (Package.swift), Meh (mehkfile / *.meh / *.mod), Creo (fiat), Cargo, Make, NPM, and Git.")
				bullet("Customise markers and commands in Settings → Commands.")
			}

		case .shell:
			topicHeader("Shell Commands (!)", subtitle: "Run ad-hoc shell commands in a transient output window.")
			helpCard("Running Commands") {
				bullet("Start your query with ! followed by any shell command, such as !ls -la or !git status.")
				bullet("Press ↩ to execute in Riff-Raff's transient output drawer with Stop, Rerun, and Copy buttons.")
				bullet("Use the micro-sidebar's Run in Terminal.app action when you need an interactive Terminal session.")
			}
			helpCard("Tab Completion & Preferences") {
				bullet("Type ! (or a partial command name such as !gi) and press Tab before typing arguments to complete executables from PATH.")
				bullet("Configure the default working directory (defaults to $HOME) and choose between System $PATH or a custom directory list in Settings → Shell.")
			}

		case .internalCommands:
			topicHeader("Internal Commands (@)", subtitle: "Built-in commands for controlling Riff-Raff directly from the search bar.")
			helpCard("Available Commands") {
				shortcutRow("@help", "Open this Riff-Raff Help window")
				shortcutRow("@quit", "Quit Riff-Raff immediately")
			}

		case .keywordsAndWorkflows:
			topicHeader("Keywords, Clipboard & Workflows", subtitle: "Automate web searches, shell templates, and multi-step pipelines.")
			helpCard("Keywords & Clipboard") {
				bullet("Built-in keywords: g (Google), d (DuckDuckGo), gh (GitHub), and sh (Shell Command).")
				bullet("Type cb (or your configured clipboard keyword) to filter recent clipboard history; concealed password-manager entries are skipped.")
			}
			helpCard("Multi-Step Workflows") {
				bullet("Chain Shell Command, Open URL, Launch App, Copy to Clipboard, and Reveal in Finder steps in Settings → Workflows.")
				bullet("Use placeholders {path}, {dir}, {name}, {query}, and {prev} (output of the previous step) in step values.")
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
