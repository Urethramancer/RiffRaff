import AppKit
import Foundation
import Observation

/// Routes typed launcher input to path browsing, keyword actions, or app/Spotlight search.
@Observable
final class QueryRouter {
	var query: String = "" {
		didSet {
			scheduleUpdate()
		}
	}

	private(set) var mode: QueryMode = .empty
	private(set) var results: [LauncherItem] = []
	private(set) var isSearchingSpotlight: Bool = false
	var showExcludedItems: Bool = false {
		didSet {
			if showExcludedItems != oldValue {
				scheduleUpdate()
			}
		}
	}

	private let configStore: ConfigStore
	private let usageTracker: UsageTracker
	private let spotlightService: SpotlightSearchService
	private let pathBrowser: PathBrowserService
	private let clipboardHistory: ClipboardHistoryService?
	private let processTracker: LaunchedProcessTracker?
	private var spotlightDebounceTask: Task<Void, Never>?

	init(
		configStore: ConfigStore,
		usageTracker: UsageTracker,
		spotlightService: SpotlightSearchService,
		pathBrowser: PathBrowserService,
		clipboardHistory: ClipboardHistoryService? = nil,
		processTracker: LaunchedProcessTracker? = nil
	) {
		self.configStore = configStore
		self.usageTracker = usageTracker
		self.spotlightService = spotlightService
		self.pathBrowser = pathBrowser
		self.clipboardHistory = clipboardHistory
		self.processTracker = processTracker
	}

	func refresh() {
		scheduleUpdate()
	}

	func clear() {
		spotlightDebounceTask?.cancel()
		spotlightService.stopFileQuery()
		isSearchingSpotlight = false
		showExcludedItems = false
		query = ""
	}

	/// Pure helper exposed for testing query mode classification.
	static func classifyMode(
		query: String,
		keywords: [KeywordRule],
		clipboardKeyword: String = "cb",
		clipboardEnabled: Bool = true
	) -> QueryMode {
		let trimmedLeft = String(query.drop(while: { $0.isWhitespace }))
		guard !trimmedLeft.isEmpty else { return .empty }

		if trimmedLeft.hasPrefix("!") {
			let command = String(trimmedLeft.dropFirst()).trimmingCharacters(in: .whitespaces)
			return .shellCommand(command: command)
		}

		if trimmedLeft.hasPrefix("@") {
			let internalQuery = String(trimmedLeft.dropFirst()).trimmingCharacters(in: .whitespaces)
			return .internalCommand(query: internalQuery)
		}

		if PathBrowserService.looksLikePath(trimmedLeft) {
			let resolved = PathBrowserService.resolvePartialPath(trimmedLeft)
			return .path(directoryURL: resolved.directoryURL, filterPrefix: resolved.filterPrefix)
		}

		if let spaceIdx = trimmedLeft.firstIndex(where: { $0.isWhitespace }) {
			let token = String(trimmedLeft[..<spaceIdx])
			let remainder = String(trimmedLeft[trimmedLeft.index(after: spaceIdx)...])
				.trimmingCharacters(in: .whitespaces)
			if clipboardEnabled, !clipboardKeyword.isEmpty,
			   clipboardKeyword.caseInsensitiveCompare(token) == .orderedSame {
				return .clipboardHistory(filter: remainder)
			}
			if let rule = keywords.first(where: { $0.keyword.caseInsensitiveCompare(token) == .orderedSame }) {
				return .keyword(rule: rule, argument: remainder)
			}
		} else {
			if clipboardEnabled, !clipboardKeyword.isEmpty,
			   clipboardKeyword.caseInsensitiveCompare(trimmedLeft) == .orderedSame {
				return .clipboardHistory(filter: "")
			}
			if let rule = keywords.first(where: { $0.keyword.caseInsensitiveCompare(trimmedLeft) == .orderedSame }) {
				return .keyword(rule: rule, argument: "")
			}
		}

		return .search
	}

	private func scheduleUpdate() {
		spotlightDebounceTask?.cancel()
		spotlightService.stopFileQuery()
		isSearchingSpotlight = false

		let currentQuery = query
		let config = configStore.config
		let classified = Self.classifyMode(
			query: currentQuery,
			keywords: config.keywords,
			clipboardKeyword: config.clipboardKeyword,
			clipboardEnabled: config.clipboardHistoryEnabled
		)
		mode = classified

		switch classified {
		case .empty:
			results = []

		case .clipboardHistory(let filter):
			results = clipboardItems(filter: filter, limit: max(config.maxResults, 20))

		case .path:
			results = pathBrowser.browse(input: currentQuery, limit: max(config.maxResults, 24))

		case .shellCommand(let command):
			results = shellCommandItems(for: command, config: config)

		case .internalCommand(let internalQuery):
			results = internalCommandItems(for: internalQuery)

		case .keyword(let rule, let argument):
			let matchingRules = config.keywords.filter {
				$0.keyword.caseInsensitiveCompare(rule.keyword) == .orderedSame
			}
			var keywordItems = matchingRules.map { matchedRule in
				makeKeywordItem(rule: matchedRule, argument: argument)
			}
			// When only the bare keyword is typed (no space yet), also surface matching apps beneath it
			let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
			if !currentQuery.contains(" ") && !trimmed.isEmpty {
				let appMatches = spotlightService.searchApplications(
					query: trimmed,
					usageTracker: usageTracker,
					limit: max(4, config.maxResults - keywordItems.count),
					excludedPatterns: config.excludedPathPatterns,
					includeExcluded: showExcludedItems
				)
				keywordItems.append(contentsOf: appMatches)
			}
			results = keywordItems

		case .search:
			let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
			let maxResults = config.maxResults
			let includeExcluded = showExcludedItems
			let appMatches = spotlightService.searchApplications(
				query: trimmed,
				usageTracker: usageTracker,
				limit: maxResults,
				excludedPatterns: config.excludedPathPatterns,
				includeExcluded: includeExcluded
			)
			let keywordHints = matchingKeywordHints(query: trimmed, rules: config.keywords)
			let workflowItems = matchingWorkflowItems(query: trimmed, workflows: config.workflows)
			let commandItems = activeCommandItems(for: trimmed)
			let immediate = mergeAndSort(
				appMatches,
				keywordHints + workflowItems + commandItems + calculatorItems(for: trimmed) + utilityItems(for: trimmed),
				limit: maxResults
			)
			results = immediate

			if trimmed.count >= 2 {
				isSearchingSpotlight = true
				spotlightDebounceTask = Task { [weak self] in
					try? await Task.sleep(for: .milliseconds(90))
					guard !Task.isCancelled, let self else { return }
					self.spotlightService.searchSpotlightFiles(
						query: trimmed,
						usageTracker: self.usageTracker,
						limit: maxResults,
						excludedPatterns: config.excludedPathPatterns,
						includeExcluded: includeExcluded
					) { [weak self] fileMatches in
						guard let self, self.query == currentQuery else { return }
						self.isSearchingSpotlight = false
						self.results = self.mergeAndSort(immediate, fileMatches, limit: maxResults)
					}
				}
			}
		}
	}

	private func makeKeywordItem(rule: KeywordRule, argument: String) -> LauncherItem {
		let expanded = rule.expandedTarget(rawQuery: argument)
		let browserLabel: String
		let icon: NSImage

		switch rule.actionKind {
		case .urlTemplate:
			if let bundleID = rule.browserBundleID,
			   let browser = configStore.installedBrowsers.first(where: { $0.bundleID == bundleID }) {
				browserLabel = browser.name
				icon = NSWorkspace.shared.icon(forFile: browser.url.path)
			} else {
				browserLabel = "Default Browser"
				icon = NSImage(systemSymbolName: "safari", accessibilityDescription: nil)
					?? NSWorkspace.shared.icon(forFile: "/Applications/Safari.app")
			}
		case .shellCommand:
			browserLabel = rule.runInTerminal ? "Terminal" : "In-App Output"
			icon = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil) ?? NSImage()
		case .launchApp:
			browserLabel = "Launch Application"
			icon = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
		}

		icon.size = NSSize(width: 32, height: 32)
		let argsSuffix = rule.arguments.isEmpty ? "" : "  [\(rule.arguments.joined(separator: " "))]"
		let subtitle = argument.isEmpty
			? "Type query after '\(rule.keyword) ' → \(browserLabel)\(argsSuffix)"
			: "\(expanded)  •  \(browserLabel)\(argsSuffix)"

		return LauncherItem(
			id: "kw:\(rule.id.uuidString):\(argument)",
			kind: .keywordAction(rule: rule, rawArgument: argument, expandedTarget: expanded),
			title: argument.isEmpty ? rule.title : "\(rule.title): \(argument)",
			subtitle: subtitle,
			url: URL(string: expanded),
			uti: nil,
			score: 1200.0,
			icon: icon
		)
	}

	private func matchingKeywordHints(query: String, rules: [KeywordRule]) -> [LauncherItem] {
		rules.compactMap { rule in
			guard let score = FuzzyMatcher.score(query: query, candidate: rule.keyword)
					?? FuzzyMatcher.score(query: query, candidate: rule.title) else {
				return nil
			}
			var item = makeKeywordItem(rule: rule, argument: "")
			item = LauncherItem(
				id: item.id,
				kind: item.kind,
				title: item.title,
				subtitle: "Keyword '\(rule.keyword)' — \(item.subtitle)",
				url: item.url,
				uti: item.uti,
				score: score * 0.65,
				icon: item.icon
			)
			return item
		}
	}

	private func calculatorItems(for query: String) -> [LauncherItem] {
		guard let result = MathEvaluator.evaluate(query) else { return [] }
		let expr = query.hasPrefix("=")
			? String(query.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
			: query
		let icon = NSImage(systemSymbolName: "equal.square.fill", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)
		return [
			LauncherItem(
				id: "util:calc:\(expr)",
				kind: .utility(.calculator(expression: expr, result: result)),
				title: "= \(result)",
				subtitle: "\(expr)  •  Press ↩ or ⌘C to copy",
				url: nil,
				uti: nil,
				score: 1400.0,
				icon: icon
			)
		]
	}

	private func clipboardItems(filter: String, limit: Int) -> [LauncherItem] {
		guard let clipboardHistory else { return [] }
		let formatter = RelativeDateTimeFormatter()
		formatter.unitsStyle = .abbreviated
		let icon = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)
		let now = Date()

		let scored: [LauncherItem] = clipboardHistory.entries.enumerated().compactMap { index, entry in
			let score: Double
			if filter.isEmpty {
				score = 1000.0 - Double(index)
			} else if let fuzzy = FuzzyMatcher.score(query: filter, candidate: entry.text) {
				score = fuzzy + max(0.0, 20.0 - Double(index))
			} else {
				return nil
			}
			let preview = entry.text
				.replacingOccurrences(of: "\r\n", with: " ")
				.replacingOccurrences(of: "\n", with: " ")
				.trimmingCharacters(in: .whitespacesAndNewlines)
			let source = entry.sourceApp ?? "Clipboard"
			let age = formatter.localizedString(for: entry.copiedAt, relativeTo: now)
			return LauncherItem(
				id: "clip:\(entry.id.uuidString)",
				kind: .clipboardEntry(entry),
				title: preview,
				subtitle: "\(source)  •  \(age)  •  \(entry.text.count) chars",
				url: nil,
				uti: nil,
				score: score,
				icon: icon
			)
		}

		return Array(scored.sorted { $0.score > $1.score }.prefix(limit))
	}

	private func matchingWorkflowItems(query: String, workflows: [WorkflowRule]) -> [LauncherItem] {
		let icon = NSImage(systemSymbolName: "flowchart", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)

		return workflows.compactMap { rule in
			guard rule.triggerKind == .keyword else { return nil }
			let kw = rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
			var arg = ""
			var score: Double?

			if !kw.isEmpty {
				if query.caseInsensitiveCompare(kw) == .orderedSame {
					score = 1150.0
				} else if query.lowercased().hasPrefix(kw.lowercased() + " ") {
					arg = String(query.dropFirst(kw.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
					score = 1180.0
				}
			}

			if score == nil {
				score = FuzzyMatcher.score(query: query, candidate: rule.name).map { $0 * 0.7 }
			}
			guard let finalScore = score else { return nil }

			let stepSummary = "\(rule.steps.count) step\(rule.steps.count == 1 ? "" : "s")"
			let subtitle = arg.isEmpty ? "Workflow (\(stepSummary))" : "\(stepSummary)  •  Arg: \(arg)"
			return LauncherItem(
				id: "wf:\(rule.id.uuidString):\(arg)",
				kind: .workflowAction(rule: rule, argument: arg),
				title: arg.isEmpty ? rule.name : "\(rule.name): \(arg)",
				subtitle: subtitle,
				url: nil,
				uti: nil,
				score: finalScore,
				icon: icon
			)
		}
	}

	private func activeCommandItems(for query: String) -> [LauncherItem] {
		guard let processTracker, !processTracker.activeCommands.isEmpty else { return [] }
		let icon = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)

		return processTracker.activeCommands.compactMap { info in
			let score = FuzzyMatcher.score(query: query, candidate: info.command)
				?? FuzzyMatcher.score(query: query, candidate: "running")
			guard let score else { return nil }
			return LauncherItem(
				id: "cmd-running:\(info.id.uuidString)",
				kind: .runningCommand(info),
				title: "Running: \(info.command)",
				subtitle: "PID \(info.pid)  •  \(info.workingDirectory.lastPathComponent)  •  ↩ Stop",
				url: info.workingDirectory,
				uti: nil,
				score: score + 110.0,
				icon: icon
			)
		}
	}

	private func shellCommandItems(for command: String, config: RiffRaffConfig) -> [LauncherItem] {
		let icon = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)
		let workingDir = config.resolvedShellWorkingDirectory()
		let workingDirLabel = PathBrowserService.formatInputPath(for: workingDir, appendTrailingSlash: false)

		var items: [LauncherItem] = []
		if !command.isEmpty {
			items.append(
				LauncherItem(
					id: "shell-run:\(command)",
					kind: .shellCommand(command: command),
					title: command,
					subtitle: "Run in \(workingDirLabel)  •  ↩ Shell Window",
					url: workingDir,
					uti: nil,
					score: 1500.0,
					icon: icon
				)
			)
		}

		// Suggest matching executables from PATH when typing the first token.
		if !command.contains(where: { $0.isWhitespace }) {
			let pathDirs = config.resolvedCommandPathDirectories()
			let matches = ShellCommandService.matchingExecutables(
				prefix: command,
				in: pathDirs,
				limit: max(config.maxResults, 16)
			)
			let suggestionIcon = NSImage(systemSymbolName: "chevron.right.square", accessibilityDescription: nil) ?? icon
			suggestionIcon.size = NSSize(width: 32, height: 32)

			for (index, executable) in matches.enumerated() where executable != command {
				items.append(
					LauncherItem(
						id: "shell-suggest:\(executable)",
						kind: .shellCommand(command: executable),
						title: executable,
						subtitle: "Executable in PATH  •  Tab to complete, ↩ to run",
						url: workingDir,
						uti: nil,
						score: 1000.0 - Double(index),
						icon: suggestionIcon
					)
				)
			}
		}

		if items.isEmpty {
			items.append(
				LauncherItem(
					id: "shell-prompt",
					kind: .shellCommand(command: ""),
					title: "Run Shell Command",
					subtitle: "Type a command after '!' (e.g. !ls) or press Tab to complete from PATH",
					url: workingDir,
					uti: nil,
					score: 1500.0,
					icon: icon
				)
			)
		}

		return items
	}

	private func internalCommandItems(for query: String) -> [LauncherItem] {
		let catalog: [(id: String, keyword: String, action: UtilityAction, title: String, subtitle: String, symbol: String)] = [
			("internal:help", "help", .openHelp, "@help — Riff-Raff Help", "Open the user guide and keyboard shortcuts window", "questionmark.circle"),
			("internal:quit", "quit", .quitApp, "@quit — Quit Riff-Raff", "Quit Riff-Raff immediately", "power")
		]

		let scored: [LauncherItem] = catalog.compactMap { entry in
			let score: Double
			if query.isEmpty {
				score = entry.keyword == "help" ? 1200.0 : 1100.0
			} else if let kwScore = FuzzyMatcher.score(query: query, candidate: entry.keyword) {
				score = kwScore + 200.0
			} else if let titleScore = FuzzyMatcher.score(query: query, candidate: entry.title) {
				score = titleScore
			} else {
				return nil
			}
			let icon = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil) ?? NSImage()
			icon.size = NSSize(width: 32, height: 32)
			return LauncherItem(
				id: entry.id,
				kind: .utility(entry.action),
				title: entry.title,
				subtitle: entry.subtitle,
				url: nil,
				uti: nil,
				score: score,
				icon: icon
			)
		}

		return scored.sorted { $0.score > $1.score }
	}

	private func utilityItems(for query: String) -> [LauncherItem] {
		let catalog: [(id: String, action: UtilityAction, title: String, subtitle: String, symbol: String, aliases: [String])] = [
			("util:help", .openHelp, "Riff-Raff Help", "Open the user guide and keyboard shortcuts (@help)", "questionmark.circle", ["help", "guide", "manual"]),
			("util:settings", .openSettings, "Riff-Raff Settings", "Configure hotkeys, keywords, and commands (⌘,)", "gearshape", ["settings", "preferences", "config"]),
			("util:reload", .reloadConfig, "Reload Riff-Raff Config", "Re-read config.json and refresh application index", "arrow.clockwise", ["reload", "refresh"]),
			("util:clear-clip", .clearClipboardHistory, "Clear Clipboard History", "Erase all saved clipboard history entries", "trash", ["clear clipboard", "empty clipboard"]),
			("util:sleep-display", .sleepDisplay, "Sleep Display", "Turn off displays immediately", "display", ["sleep display", "screen off", "lock"]),
			("util:sleep-mac", .sleepMac, "Sleep Mac", "Put this Mac to sleep", "moon.fill", ["sleep", "suspend"])
		]

		return catalog.compactMap { entry in
			var best = FuzzyMatcher.score(query: query, candidate: entry.title)
			for alias in entry.aliases {
				if let s = FuzzyMatcher.score(query: query, candidate: alias) {
					let weighted = s * 0.95
					if best == nil || weighted > best! {
						best = weighted
					}
				}
			}
			guard let score = best else { return nil }
			let icon = NSImage(systemSymbolName: entry.symbol, accessibilityDescription: nil) ?? NSImage()
			icon.size = NSSize(width: 32, height: 32)
			return LauncherItem(
				id: entry.id,
				kind: .utility(entry.action),
				title: entry.title,
				subtitle: entry.subtitle,
				url: nil,
				uti: nil,
				score: score + 60.0,
				icon: icon
			)
		}
	}

	private func mergeAndSort(_ primary: [LauncherItem], _ secondary: [LauncherItem], limit: Int) -> [LauncherItem] {
		var byID: [String: LauncherItem] = [:]
		for item in primary + secondary {
			if let existing = byID[item.id] {
				if item.score > existing.score {
					byID[item.id] = item
				}
			} else {
				byID[item.id] = item
			}
		}
		return Array(byID.values.sorted { $0.score > $1.score }.prefix(limit))
	}
}
