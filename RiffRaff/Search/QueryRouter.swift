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

	private let configStore: ConfigStore
	private let usageTracker: UsageTracker
	private let spotlightService: SpotlightSearchService
	private let pathBrowser: PathBrowserService
	private var spotlightDebounceTask: Task<Void, Never>?

	init(
		configStore: ConfigStore,
		usageTracker: UsageTracker,
		spotlightService: SpotlightSearchService,
		pathBrowser: PathBrowserService
	) {
		self.configStore = configStore
		self.usageTracker = usageTracker
		self.spotlightService = spotlightService
		self.pathBrowser = pathBrowser
	}

	func refresh() {
		scheduleUpdate()
	}

	func clear() {
		spotlightDebounceTask?.cancel()
		spotlightService.stopFileQuery()
		isSearchingSpotlight = false
		query = ""
	}

	/// Pure helper exposed for testing query mode classification.
	static func classifyMode(query: String, keywords: [KeywordRule]) -> QueryMode {
		let trimmedLeft = String(query.drop(while: { $0.isWhitespace }))
		guard !trimmedLeft.isEmpty else { return .empty }

		if PathBrowserService.looksLikePath(trimmedLeft) {
			let resolved = PathBrowserService.resolvePartialPath(trimmedLeft)
			return .path(directoryURL: resolved.directoryURL, filterPrefix: resolved.filterPrefix)
		}

		if let spaceIdx = trimmedLeft.firstIndex(where: { $0.isWhitespace }) {
			let token = String(trimmedLeft[..<spaceIdx])
			let remainder = String(trimmedLeft[trimmedLeft.index(after: spaceIdx)...])
				.trimmingCharacters(in: .whitespaces)
			if let rule = keywords.first(where: { $0.keyword.caseInsensitiveCompare(token) == .orderedSame }) {
				return .keyword(rule: rule, argument: remainder)
			}
		} else {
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
		let classified = Self.classifyMode(query: currentQuery, keywords: config.keywords)
		mode = classified

		switch classified {
		case .empty:
			results = []

		case .path:
			results = pathBrowser.browse(input: currentQuery, limit: max(config.maxResults, 24))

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
					limit: max(4, config.maxResults - keywordItems.count)
				)
				keywordItems.append(contentsOf: appMatches)
			}
			results = keywordItems

		case .search:
			let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
			let maxResults = config.maxResults
			let appMatches = spotlightService.searchApplications(
				query: trimmed,
				usageTracker: usageTracker,
				limit: maxResults
			)
			let keywordHints = matchingKeywordHints(query: trimmed, rules: config.keywords)
			let immediate = mergeAndSort(
				appMatches,
				keywordHints + calculatorItems(for: trimmed) + utilityItems(for: trimmed),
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
						limit: maxResults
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

	private func utilityItems(for query: String) -> [LauncherItem] {
		let catalog: [(id: String, action: UtilityAction, title: String, subtitle: String, symbol: String, aliases: [String])] = [
			("util:settings", .openSettings, "Riff-Raff Settings", "Configure hotkeys, keywords, and commands (⌘,)", "gearshape", ["settings", "preferences", "config"]),
			("util:reload", .reloadConfig, "Reload Riff-Raff Config", "Re-read config.json and refresh application index", "arrow.clockwise", ["reload", "refresh"]),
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
