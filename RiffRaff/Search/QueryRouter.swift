import AppKit
import Darwin
import Foundation
import Observation

/// Routes typed launcher input to path browsing, keyword actions, or app/Spotlight search.
@Observable
final class QueryRouter {
	var query: String = "" {
		didSet {
			let command = Self.command(in: query)
			if let contextTarget, command != contextTarget.command {
				self.contextTarget = nil
			}
			if command != "process" { portInspection = nil }
			if command != "ports" && portInspection == nil { portBindings = nil }
			if command != systemSnapshot?.command.rawValue { systemSnapshot = nil }
			if query != oldValue { onQueryChange?() }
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
	private let alternativeApps: AlternativeAppsService
	private let clipboardHistory: ClipboardHistoryService?
	private let processTracker: LaunchedProcessTracker?
	private let faviconService: SiteFaviconService?
	private let locale: Locale
	private let shellCommands = ShellCommandService()
	private(set) var shellDirectory: URL?
	private var contextTarget: (command: String, url: URL)?
	var hasContextTarget: Bool { contextTarget != nil }
	private var spotlightDebounceTask: Task<Void, Never>?
	private var processSamplingTask: Task<Void, Never>?
	private var processSnapshots: [pid_t: ProcessSnapshot] = [:]
	private var processSampleAvailable: Bool?
	private var portBindings: [PortBinding]?
	private var portInspection: (query: String, port: PortBinding)?
	private var systemSnapshot: (command: SystemList, value: SystemSnapshot)?
	var onQueryChange: (() -> Void)?

	init(
		configStore: ConfigStore,
		usageTracker: UsageTracker,
		spotlightService: SpotlightSearchService,
		pathBrowser: PathBrowserService,
		clipboardHistory: ClipboardHistoryService? = nil,
		processTracker: LaunchedProcessTracker? = nil,
		alternativeApps: AlternativeAppsService = AlternativeAppsService(),
		faviconService: SiteFaviconService? = nil,
		locale: Locale = .autoupdatingCurrent
	) {
		self.configStore = configStore
		self.usageTracker = usageTracker
		self.spotlightService = spotlightService
		self.pathBrowser = pathBrowser
		self.alternativeApps = alternativeApps
		self.clipboardHistory = clipboardHistory
		self.processTracker = processTracker
		self.faviconService = faviconService
		self.locale = locale
	}

	func syncFavicons() {
		faviconService?.sync(rules: configStore.config.keywords)
	}

	private static func command(in query: String) -> String? {
		let trimmed = query.drop(while: \.isWhitespace)
		guard trimmed.first == "@" else { return nil }
		return internalParts(String(trimmed.dropFirst())).name
	}

	func searchWorkflows(for url: URL) {
		contextTarget = ("workflow", url)
		query = "@workflow "
	}

	func searchFileTools(for url: URL) {
		contextTarget = ("file", url)
		query = "@file "
	}

	func searchGit(for url: URL) {
		contextTarget = ("git", url)
		query = "@git "
	}

	func displayPortBindings(_ bindings: [PortBinding]) {
		guard Self.command(in: query) == "ports" else { return }
		portBindings = bindings
		refresh()
	}

	func displaySystemSnapshot(_ snapshot: SystemSnapshot, for list: SystemList) {
		guard Self.command(in: query) == list.rawValue else { return }
		systemSnapshot = (list, snapshot)
		refresh()
	}

	func resetSystemSnapshot() {
		systemSnapshot = nil
		refresh()
	}

	func searchProcess(from port: PortBinding) -> Bool {
		guard let identity = port.identity, ProcessIdentity.read(port.pid) == identity else { return false }
		portInspection = (query, port)
		query = "@process \(port.pid)"
		return true
	}

	var portInspectionOrigin: (query: String, itemID: String)? {
		portInspection.map { ($0.query, $0.port.id) }
	}

	func setShellDirectory(_ directory: URL?) {
		shellDirectory = directory
	}

	func refreshShellIndex() {
		shellCommands.invalidate()
		_ = shellIndex()
	}

	private func shellIndex(directory: URL? = nil) -> [ShellCommandService.Executable] {
		let directory = directory ?? shellDirectory ?? configStore.config.resolvedShellWorkingDirectory()
		let paths = configStore.config.resolvedCommandPathDirectories().map {
			URL(fileURLWithPath: $0, isDirectory: true, relativeTo: directory).standardizedFileURL.path
		}
		return shellCommands.index(for: paths) { [weak self] in
			guard let self else { return }
			switch self.mode {
			case .shellCommand: self.refresh()
			case .internalCommand(let input) where Self.internalParts(input).name == "which": self.refresh()
			default: break
			}
		}
	}

	private func whichExecutable(_ name: String) -> (url: URL?, loading: Bool) {
		let index = shellIndex(directory: configStore.config.resolvedShellWorkingDirectory())
		return (index.first { $0.name == name }?.url, shellCommands.isScanning)
	}

	func completeShell(selectedItem: LauncherItem?) -> String? {
		ShellCommandService.tabComplete(currentInput: query, index: shellIndex(),
			mode: configStore.config.pathCompletionMode, selectedItem: selectedItem)
	}

	func refresh() {
		scheduleUpdate()
	}

	func clear() {
		shellDirectory = nil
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

		if let url = directWebURL(trimmedLeft) {
			return .webURL(url)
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
		updateProcessSampling()

		switch classified {
		case .empty:
			results = []

		case .clipboardHistory(let filter):
			results = clipboardItems(filter: filter, limit: max(config.maxResults, 20))

		case .path:
			results = pathBrowser.browse(input: currentQuery, limit: max(config.maxResults, 24))

		case .webURL(let url):
			results = Self.webURLOpenItems(for: url, applications: alternativeApps.registeredApplications(for: url))

		case .shellCommand(let command):
			results = shellCommandItems(for: command, config: config)

		case .internalCommand(let internalQuery):
			refreshInternalCommands(internalQuery)

		case .keyword(let rule, let argument):
			let now = Date()
			let matchingRules = config.keywords.filter {
				$0.keyword.caseInsensitiveCompare(rule.keyword) == .orderedSame
			}
			var keywordItems = matchingRules.map { matchedRule in
				makeKeywordItem(rule: matchedRule, argument: argument, now: now)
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
			results = keywordItems.sorted(by: LauncherItem.ranksBefore)

		case .search:
			let trimmed = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
			let maxResults = max(0, config.maxResults)
			let web = config.defaultSearchEngine.flatMap { webSearchItem(for: trimmed, engine: $0) }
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
			results = Self.orderSearchResults(immediate, web: web, terms: trimmed, limit: maxResults)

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
						let local = self.mergeAndSort(immediate, fileMatches, limit: maxResults)
						self.results = Self.orderSearchResults(local, web: web, terms: trimmed, limit: maxResults)
					}
				}
			}
		}
	}

	private static let commonFileExtensions: Set<String> = [
		"swift", "json", "yaml", "yml", "toml", "xml", "plist", "txt", "md", "markdown", "rst",
		"pdf", "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "mp3", "mp4", "mov", "wav",
		"zip", "tar", "gz", "bz2", "xz", "dmg", "pkg", "app", "ipa", "xcproj", "xcodeproj",
		"xcworkspace", "pbxproj", "cpp", "hpp", "rs", "go", "py", "rb", "js", "ts", "tsx", "jsx",
		"css", "scss", "html", "htm", "sh", "zsh", "bash", "sql", "csv", "tsv", "log", "ini",
		"cfg", "conf", "env", "lock", "bak", "tmp", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
		"pages", "numbers", "key", "rtf", "pxd", "psd", "sketch", "fig", "ttf", "otf", "woff", "woff2"
	]

	private static func directWebURL(_ input: String) -> URL? {
		let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
		let scheme = value.prefix(while: { $0.isASCII && $0.isLetter }).lowercased()
		if ["http", "https"].contains(scheme), value.dropFirst(scheme.count).hasPrefix(":") {
			let target = value.dropFirst(scheme.count + 1)
			return NetworkToolQuery.httpURL(target.hasPrefix("//") ? value : "\(scheme)://\(target)")
		}

		guard let url = NetworkToolQuery.httpURL("https://\(value)"), let host = url.host(percentEncoded: false) else {
			return nil
		}
		let domain = host.hasSuffix(".") ? host.dropLast() : host[...]
		let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
		guard labels.count >= 2,
			let tld = labels.last, tld.count >= 2, tld.allSatisfy({ $0.isASCII && $0.isLetter }),
			labels.allSatisfy({ label in
				!label.isEmpty && label.first != "-" && label.last != "-"
					&& label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
			}) else { return nil }
		let hasExplicitURLSyntax = value.contains("/") || value.contains(":") || value.contains("?") || value.contains("#")
		if !hasExplicitURLSyntax && labels.count == 2 && commonFileExtensions.contains(tld.lowercased()) {
			return nil
		}
		return url
	}

	static func webURLOpenItems(for url: URL, applications: [RegisteredAppOption]) -> [LauncherItem] {
		let items = applications.map { app in
			LauncherItem(id: "open-web-url:\(app.id)", kind: .utility(.openWebURL(applicationURL: app.url)),
				title: "Open in \(app.name)",
				subtitle: app.isDefault ? "Default browser  •  \(url.absoluteString)" : url.absoluteString,
				url: url, uti: nil, score: 0, icon: app.icon)
		}
		if applications.first?.isDefault == true { return items }
		let fallback = LauncherItem(id: "open-web-url:default", kind: .utility(.openWebURL(applicationURL: nil)),
			title: "Open in Default Browser", subtitle: url.absoluteString, url: url, uti: nil, score: 0,
			icon: NSImage(systemSymbolName: "globe", accessibilityDescription: nil) ?? NSImage())
		return [fallback] + items
	}

	var webSearchResult: LauncherItem? {
		guard let webSearchTerms, configStore.config.maxResults > 0,
			let engine = configStore.config.defaultSearchEngine else { return nil }
		return webSearchItem(for: webSearchTerms, engine: engine)
	}

	var webSearchTerms: String? {
		guard case .search = mode else { return nil }
		return query.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	static func orderSearchResults(_ local: [LauncherItem], web: LauncherItem?, terms: String, limit: Int) -> [LauncherItem] {
		guard let web, limit > 0 else { return local }
		if let best = local.first, prefersLocalResult(best, terms: terms) {
			return local.count < limit ? local + [web] : local
		}
		return [web] + Array(local.prefix(limit - 1))
	}

	private static func prefersLocalResult(_ item: LauncherItem, terms: String) -> Bool {
		switch item.kind {
		case .application, .file, .directory, .steamGame:
			return item.matchClass >= 2 || FuzzyMatcher.score(query: terms, candidate: item.title).map(FuzzyMatcher.isAcronym) == true
		case .utility(.calculator):
			return true
		case .workflowAction:
			return item.matchClass >= 2
		default:
			return false
		}
	}

	private func browserAppIcon(for rule: KeywordRule) -> NSImage {
		if let bundleID = rule.browserBundleID,
		   let browser = configStore.installedBrowsers.first(where: { $0.bundleID == bundleID }) {
			let icon = NSWorkspace.shared.icon(forFile: browser.url.path)
			icon.size = NSSize(width: 32, height: 32)
			return icon
		}
		if let probeURL = SiteFaviconService.originURL(for: rule) ?? URL(string: "https://example.com"),
		   let defaultBrowserURL = NSWorkspace.shared.urlForApplication(toOpen: probeURL) {
			let icon = NSWorkspace.shared.icon(forFile: defaultBrowserURL.path)
			icon.size = NSSize(width: 32, height: 32)
			return icon
		}
		let icon = NSImage(systemSymbolName: "safari", accessibilityDescription: nil)
			?? NSWorkspace.shared.icon(forFile: "/Applications/Safari.app")
		icon.size = NSSize(width: 32, height: 32)
		return icon
	}

	private func webSearchItem(for query: String, engine: KeywordRule) -> LauncherItem? {
		guard let url = engine.searchURL(for: query) else { return nil }
		let icon = faviconService?.cachedIcon(for: engine) ?? browserAppIcon(for: engine)
		return LauncherItem(id: "web-search:\(engine.id):\(query)", kind: .utility(.webSearch(rule: engine, terms: query, url: url)),
			title: "\(engine.displayTitle): \(query)", subtitle: "⌘↩  •  \(url.host ?? "Web Search")",
			url: url, uti: nil, score: 0, icon: icon)
	}

	private func makeKeywordItem(rule: KeywordRule, argument: String, now: Date) -> LauncherItem {
		let expanded = rule.expandedTarget(rawQuery: argument)
		let browserLabel: String
		let icon: NSImage

		switch rule.actionKind {
		case .urlTemplate:
			if let bundleID = rule.browserBundleID,
			   let browser = configStore.installedBrowsers.first(where: { $0.bundleID == bundleID }) {
				browserLabel = browser.name
			} else {
				browserLabel = "Default Browser"
			}
			icon = faviconService?.cachedIcon(for: rule) ?? browserAppIcon(for: rule)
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

		let invalid = rule.actionKind == .urlTemplate && rule.searchQuery != nil &&
			rule.searchURL(for: argument.isEmpty ? "example" : argument) == nil
		return LauncherItem(
			id: "kw:\(rule.id.uuidString):\(argument)",
			kind: invalid ? .utility(.informational) : .keywordAction(rule: rule, rawArgument: argument, expandedTarget: expanded),
			title: argument.isEmpty ? rule.displayTitle : "\(rule.displayTitle): \(argument)",
			subtitle: invalid ? "Check this search engine in Settings → Keywords." : subtitle,
			url: invalid ? nil : URL(string: expanded),
			uti: nil,
			score: 1200.0 + usageTracker.scoreBonus(for: "keyword:\(rule.id)", now: now),
			icon: icon,
			matchClass: 3
		)
	}

	private func matchingKeywordHints(query: String, rules: [KeywordRule]) -> [LauncherItem] {
		let now = Date()
		return rules.compactMap { rule in
			guard let score = [rule.keyword, rule.displayTitle].compactMap({ FuzzyMatcher.score(query: query, candidate: $0) }).max() else {
				return nil
			}
			var item = makeKeywordItem(rule: rule, argument: "", now: now)
			item = LauncherItem(
				id: item.id,
				kind: item.kind,
				title: item.title,
				subtitle: "Keyword '\(rule.keyword)' — \(item.subtitle)",
				url: item.url,
				uti: item.uti,
				score: score + usageTracker.scoreBonus(for: "keyword:\(rule.id)", now: now),
				icon: item.icon,
				matchClass: FuzzyMatcher.matchClass(for: score)
			)
			return item
		}
	}

	func evaluateCalculation(locale: Locale? = nil) -> String? {
		guard case .search = mode else { return nil }
		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		let resolvedLocale = locale ?? self.locale
		if let result = MathEvaluator.evaluate(
			trimmed,
			locale: resolvedLocale,
			allowBothDecimalSeparators: configStore.config.calculatorAllowBothDecimalSeparators
		) {
			return result
		}
		return DateCalculator.evaluateNaturalQuery(
			trimmed,
			locale: resolvedLocale,
			tradition: configStore.config.holidayTradition
		)?.numericText
	}

	private func calculatorItems(for query: String) -> [LauncherItem] {
		if let result = MathEvaluator.evaluate(
			query,
			locale: locale,
			allowBothDecimalSeparators: configStore.config.calculatorAllowBothDecimalSeparators
		) {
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
					subtitle: "\(expr)  •  Press = to fill, ↩ or ⌘C to copy",
					url: nil,
					uti: nil,
					score: 1400.0,
					icon: icon,
					matchClass: 3
				)
			]
		}
		if let dateItem = DateCalculationQuery.naturalItem(
			for: query,
			locale: locale,
			tradition: configStore.config.holidayTradition
		) {
			return [dateItem]
		}
		return []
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

	private func matchingWorkflowItems(query: String, workflows: [WorkflowRule], browsing: Bool = false) -> [LauncherItem] {
		let now = Date()
		let targetURL = browsing && contextTarget?.command == "workflow" ? contextTarget?.url : nil
		var isDirectory: ObjCBool = false
		let targetExists = targetURL.map { FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory) } ?? false
		let icon = NSImage(systemSymbolName: "flowchart", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)

		return workflows.compactMap { rule in
			if let targetURL {
				guard targetExists,
					  isDirectory.boolValue ? rule.matchesDirectory(at: targetURL) : rule.matchesFile(at: targetURL) else { return nil }
			} else {
				guard rule.triggerKind == .keyword else { return nil }
			}
			let kw = rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
			var arg = ""
			var score: Double?

			if rule.triggerKind == .keyword && !kw.isEmpty {
				if query.caseInsensitiveCompare(kw) == .orderedSame {
					score = 1150.0
				} else if query.lowercased().hasPrefix(kw.lowercased() + " ") {
					arg = String(query.dropFirst(kw.count + 1)).trimmingCharacters(in: .whitespacesAndNewlines)
					score = 1180.0
				}
			}

			if score == nil {
				score = browsing && query.isEmpty ? 0 : FuzzyMatcher.score(query: query, candidate: rule.name)
				if browsing, let keywordScore = FuzzyMatcher.score(query: query, candidate: kw) {
					score = max(score ?? 0, keywordScore)
				}
			}
			guard let finalScore = score else { return nil }

			let stepSummary = "\(rule.steps.count) step\(rule.steps.count == 1 ? "" : "s")"
			let subtitle = targetURL.map { "\(stepSummary)  •  \($0.path)" }
				?? (arg.isEmpty ? "Workflow (\(stepSummary))" : "\(stepSummary)  •  Arg: \(arg)")
			return LauncherItem(
				id: "wf:\(rule.id.uuidString):\(arg)",
				kind: .workflowAction(rule: rule, argument: arg),
				title: arg.isEmpty ? rule.name : "\(rule.name): \(arg)",
				subtitle: subtitle,
				url: targetURL,
				uti: nil,
				score: finalScore + usageTracker.scoreBonus(for: "workflow:\(rule.id)", now: now),
				icon: icon,
				matchClass: finalScore >= 1150 ? 3 : FuzzyMatcher.matchClass(for: finalScore)
			)
		}
	}

	private func activeCommandItems(for query: String, listAll: Bool = false) -> [LauncherItem] {
		guard let processTracker, !processTracker.activeCommands.isEmpty else { return [] }
		let icon = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)

		return processTracker.activeCommands.compactMap { info in
			let score = query.isEmpty && listAll ? 1000 : [info.command, String(info.pid), "running"]
				.compactMap { FuzzyMatcher.score(query: query, candidate: $0) }.max()
			guard let score else { return nil }
			let snapshot = processSnapshots[info.pid].flatMap { $0.identity == info.processIdentity ? $0 : nil }
			let readings = listAll ? "  •  " + processReadings(snapshot, startedAt: info.startedAt) : ""
			return LauncherItem(
				id: "cmd-running:\(info.id.uuidString)",
				kind: .runningCommand(info),
				title: "Running: \(info.command)",
				subtitle: "PID \(info.pid)  •  \(info.workingDirectory.lastPathComponent)  •  ↩ Stop\(readings)",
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
		let workingDir = shellDirectory ?? config.resolvedShellWorkingDirectory()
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
			let mode = config.pathCompletionMode
			let eligible = ShellCommandService.eligible(shellIndex(), prefix: command, mode: mode)
			let now = Date()
			let scores: [String: Double]
			if mode == .preferNonSystem {
				scores = Dictionary(grouping: eligible, by: \.isSystem).values.reduce(into: [:]) { result, group in
					result.merge(usageTracker.shellScores(for: group.map(\.name), now: now)) { a, _ in a }
				}
			} else {
				scores = usageTracker.shellScores(for: eligible.map(\.name), now: now)
			}
			let matches = ShellCommandService.ranked(eligible, prefix: command, mode: mode, scores: scores)
				.map(\.name).filter { $0 != command }.prefix(max(config.maxResults, 16))
			let suggestionIcon = NSImage(systemSymbolName: "chevron.right.square", accessibilityDescription: nil) ?? icon
			suggestionIcon.size = NSSize(width: 32, height: 32)

			for (index, executable) in matches.enumerated() where executable != command {
				items.append(
					LauncherItem(
						id: "shell-suggest:\(executable)",
						kind: .shellCommand(command: executable),
						title: executable,
						subtitle: "In \(workingDirLabel)  •  Tab to complete, ↩ to run",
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
					subtitle: "\(workingDirLabel)  •  Type a command after '!' (e.g. !ls) or press Tab to complete from PATH",
					url: workingDir,
					uti: nil,
					score: 1500.0,
					icon: icon
				)
			)
		}

		return items
	}

	func refreshProcesses() {
		guard case .internalCommand(let query) = mode, Self.internalParts(query).name == "procs" else { return }
		refreshInternalCommands(query)
	}

	private func updateProcessSampling() {
		guard case .internalCommand(let query) = mode, ["procs", "process"].contains(Self.internalParts(query).name) else {
			processSamplingTask?.cancel()
			processSamplingTask = nil
			processSnapshots = [:]
			processSampleAvailable = nil
			return
		}
		guard processSamplingTask == nil else { return }
		processSamplingTask = Task { [weak self] in
			var previous: [ProcessIdentity: ProcessSnapshot] = [:]
			while !Task.isCancelled {
				let snapshots = await ProcessSnapshot.sample(previous: previous)
				guard !Task.isCancelled, self != nil else { return }
				previous = Dictionary(uniqueKeysWithValues: (snapshots ?? [:]).values.map { ($0.identity, $0) })
				self?.publishProcessSample(snapshots)
				try? await Task.sleep(for: .seconds(1))
			}
		}
	}

	private func publishProcessSample(_ snapshots: [pid_t: ProcessSnapshot]?) {
		processSnapshots = snapshots ?? [:]
		processSampleAvailable = snapshots != nil
		if case .internalCommand(let query) = mode { refreshInternalCommands(query) }
	}

	private static func internalParts(_ query: String) -> (name: String, argument: String) {
		let parts = query.split(maxSplits: 1, whereSeparator: \.isWhitespace)
		return (parts.first?.lowercased() ?? "", parts.count > 1
			? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : "")
	}

	private func refreshInternalCommands(_ query: String) {
		let (name, argument) = Self.internalParts(query)
		let updated: [LauncherItem]
		if let toolItems = NetworkToolQuery.items(command: name, argument: argument, ports: portBindings) {
			if results != toolItems { results = toolItems }
			return
		}
		if let toolItems = SystemToolQuery.items(command: name, argument: argument, snapshot: systemSnapshot?.value,
			mappings: configStore.config.macOSShortcuts) {
			if results != toolItems { results = toolItems }
			return
		}
		if let toolItems = TextToolQuery.items(command: name, argument: argument, rawQuery: self.query,
			directory: configStore.config.resolvedShellWorkingDirectory()) {
			if results != toolItems { results = toolItems }
			return
		}
		if let toolItems = DeveloperToolQuery.items(command: name, argument: argument,
			directory: configStore.config.resolvedShellWorkingDirectory(), selectedTarget: contextTarget?.url,
			history: usageTracker.recentSSHDestinations(limit: configStore.config.maxResults), which: whichExecutable(argument)) {
			if results != toolItems { results = toolItems }
			return
		}
		if let toolItems = ConversionToolQuery.items(command: name, argument: argument,
			directory: configStore.config.resolvedShellWorkingDirectory(),
			selectedFile: contextTarget?.command == "file" ? contextTarget?.url : nil) {
			if results != toolItems { results = toolItems }
			return
		}
		if let dateItems = DateCalculationQuery.items(
			command: name,
			argument: argument,
			locale: locale,
			tradition: configStore.config.holidayTradition
		) {
			if results != dateItems { results = dateItems }
			return
		}
		switch name {
		case "uptime":
			updated = [uptimeItem()]
		case "recent", "frequent":
			updated = historyItems(argument: argument, frequent: name == "frequent")
		case "workflow":
			let items = matchingWorkflowItems(query: argument, workflows: configStore.config.workflows, browsing: true)
			updated = items.isEmpty ? [
				infoItem(id: "workflow:empty", title: "No matching workflows",
					subtitle: (contextTarget?.url).map { "Target: \($0.path)" } ?? "Select a file or folder and press ⌘⇧W to find its workflows.",
					symbol: "flowchart")
			] : Array(items.sorted(by: LauncherItem.ranksBefore).prefix(max(0, configStore.config.maxResults)))
		case "procs":
			let scope = Self.internalParts(argument)
			let scoped = ["apps", "jobs", "tracked"].contains(scope.name)
			let items = processItems(scope: scoped ? scope.name : "", filter: scoped ? scope.argument : argument)
			updated = items.isEmpty ? [
				LauncherItem(id: "procs:empty", kind: .utility(.showProcesses), title: "No matching processes",
					subtitle: "Filter by app or command name, or PID", url: nil, uti: nil, score: 0,
					icon: NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil) ?? NSImage())
			] : items
		case "process":
			updated = systemProcessItems(filter: argument)
		case "prefs":
			let tabs = SettingsTab.allCases.filter { argument.isEmpty ? $0 == .general : $0.rawValue.hasPrefix(argument.lowercased()) }
			let icon = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil) ?? NSImage()
			updated = tabs.isEmpty ? [
				LauncherItem(id: "prefs:unknown", kind: .utility(.invalidPreferences), title: "Unknown Settings tab",
					subtitle: "General, Search, Keywords, Commands, Workflows, Shell", url: nil, uti: nil, score: 0, icon: icon)
			] : tabs.map { tab in
				LauncherItem(id: "prefs:\(tab.rawValue)", kind: .utility(.openSettings(tab)), title: "Open \(tab.title) Settings",
					subtitle: "↩ Open Settings", url: nil, uti: nil, score: 0, icon: icon)
			}
		default:
			updated = internalCommandItems(for: query)
		}
		if results != updated { results = updated }
	}

	private func uptimeItem(now: Date = Date()) -> LauncherItem {
		var bootTime = timeval()
		var size = MemoryLayout<timeval>.size
		guard sysctlbyname("kern.boottime", &bootTime, &size, nil, 0) == 0, bootTime.tv_sec > 0 else {
			return infoItem(id: "uptime", title: "System uptime unavailable", subtitle: "macOS did not return a startup time.", symbol: "clock")
		}
		let started = Date(timeIntervalSince1970: Double(bootTime.tv_sec) + Double(bootTime.tv_usec) / 1_000_000)
		let format = DateComponentsFormatter()
		format.allowedUnits = [.day, .hour, .minute]
		format.unitsStyle = .full
		let elapsed = format.string(from: max(0, now.timeIntervalSince(started))) ?? "0 minutes"
		return infoItem(id: "uptime", title: "Up for \(elapsed)",
			subtitle: "Started \(started.formatted(date: .abbreviated, time: .shortened))", symbol: "clock")
	}

	private func infoItem(id: String, title: String, subtitle: String, symbol: String) -> LauncherItem {
		LauncherItem(id: id, kind: .utility(.informational), title: title, subtitle: subtitle,
			url: nil, uti: nil, score: 0, icon: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
	}

	private func processItems(scope: String, filter: String) -> [LauncherItem] {
		_ = processTracker?.liveTrackedApps()
		var items = scope == "apps" ? [] : activeCommandItems(for: filter, listAll: true)
		for app in NSWorkspace.shared.runningApplications where scope != "jobs" && !app.isTerminated {
			guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
				  let identity = AppInstance(app) else { continue }
			let name = app.localizedName ?? app.bundleIdentifier ?? "App"
			let tracked = processTracker?.wasLaunchedByRiffRaff(runningApp: app) == true
			guard scope != "tracked" || tracked else { continue }
			let match = [name, String(identity.pid), app.bundleIdentifier ?? ""]
				.compactMap { FuzzyMatcher.score(query: filter, candidate: $0) }.max()
			guard filter.isEmpty || match != nil else { continue }
			let snapshot = processSnapshots[identity.pid].flatMap {
				abs($0.identity.startedAt.timeIntervalSince(identity.launchDate)) < 0.001 ? $0 : nil
			}
			let readings = processReadings(snapshot, startedAt: identity.launchDate)
			items.append(LauncherItem(id: "running-app:\(identity.pid):\(identity.launchDate.timeIntervalSinceReferenceDate)",
				kind: .runningApp(identity), title: name, subtitle: "PID \(identity.pid)  •  \(readings)" + (tracked ? "  •  Started by Riff-Raff" : ""),
				url: identity.bundleURL, uti: nil, score: match ?? 1000, icon: app.icon ?? NSImage()))
		}
		return items.sorted {
			if $0.score != $1.score { return $0.score > $1.score }
			if $0.title != $1.title { return ShellCommandService.namePrecedes($0.title, $1.title) }
			return $0.id < $1.id
		}
	}

	private func processReadings(_ snapshot: ProcessSnapshot?, startedAt: Date) -> String {
		let seconds = max(0, Int(Date().timeIntervalSince(startedAt)))
		let elapsed = Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond))
		return "\(snapshot?.readings ?? "CPU Unavailable  •  RSS Unavailable")  •  Elapsed \(elapsed)"
	}

	private func systemProcessItems(filter: String) -> [LauncherItem] {
		let icon = NSImage(systemSymbolName: "cpu", accessibilityDescription: nil) ?? NSImage()
		let numericPID = pid_t(filter)
		let items = processSnapshots.values.compactMap { snapshot -> LauncherItem? in
			if let port = portInspection?.port, numericPID == port.pid, snapshot.identity != port.identity { return nil }
			let score: Double?
			if filter.isEmpty {
				score = 0
			} else if let numericPID {
				score = numericPID == snapshot.identity.pid ? 1000 : nil
			} else {
				score = [snapshot.name, snapshot.path ?? ""].compactMap { FuzzyMatcher.score(query: filter, candidate: $0) }.max()
			}
			guard let score else { return nil }
			return LauncherItem(id: snapshot.id, kind: .systemProcess(snapshot), title: snapshot.name,
				subtitle: "PID \(snapshot.identity.pid)  •  \(snapshot.readings)", url: nil, uti: nil, score: score,
				icon: icon, details: snapshot.details)
		}
		if items.isEmpty {
			let title = switch processSampleAvailable {
			case nil: "Sampling system processes…"
			case false: "Process list unavailable"
			case true: "No matching processes"
			}
			return [infoItem(id: "process:empty", title: title, subtitle: "Filter by name, PID or executable path.", symbol: "cpu")]
		}
		return items.sorted {
			if $0.score != $1.score { return $0.score > $1.score }
			if $0.title != $1.title { return $0.title.localizedStandardCompare($1.title) == .orderedAscending }
			return $0.id < $1.id
		}
	}

	private func historyItems(argument: String, frequent: Bool) -> [LauncherItem] {
		let scope = Self.internalParts(argument)
		let filter = ["launches", "shell"].contains(scope.name) ? scope.argument : argument
		let config = configStore.config
		let limit = max(0, config.maxResults)
		let items: [LauncherItem]
		if scope.name == "shell" {
			let icon = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil) ?? NSImage()
			items = Array(UsageTracker.ordered(usageTracker.shellRecords(), frequent: frequent)
				.filter { filter.isEmpty || FuzzyMatcher.score(query: filter, candidate: $0.key) != nil }
				.prefix(limit).map { name, record in
					LauncherItem(id: "history:shell:\(name)", kind: .shellHistory(executable: name), title: name,
						subtitle: "\(record.count) uses  •  ↩ Edit shell command", url: nil, uti: nil, score: 0, icon: icon)
				})
		} else {
			let games = spotlightService.steamGames
			let keys = RecentLaunches.orderedKeys(records: usageTracker.launchRecords(), steamGames: games, frequent: frequent,
				excludedPatterns: config.excludedPathPatterns, includeExcluded: showExcludedItems)
			items = RecentLaunches.items(keys: keys, apps: spotlightService.applications, steamGames: games, filter: filter,
				limit: limit, excludedPatterns: config.excludedPathPatterns, includeExcluded: showExcludedItems)
		}
		return items.isEmpty ? [infoItem(id: "history:empty", title: "No matching history", subtitle: "Filter launch or shell history by name.", symbol: "clock.arrow.circlepath")] : items
	}

	private func internalCommandItems(for query: String) -> [LauncherItem] {
		let catalog: [(id: String, keyword: String, action: UtilityAction, title: String, subtitle: String, symbol: String)] = [
			("internal:help", "help", .openHelp, "@help — Riff-Raff Help", "Open the user guide and keyboard shortcuts window", "questionmark.circle"),
			("internal:reload", "reload", .reloadConfig, "@reload — Reload Config", "Apply config.json and refresh services", "arrow.clockwise"),
			("internal:sleep", "sleep", .sleepMac, "@sleep — Sleep Mac", "Put this Mac to sleep", "moon.fill"),
			("internal:uptime", "uptime", .searchInternal("uptime"), "@uptime — System Uptime", "Show the time since the Mac started", "clock"),
			("internal:reindex", "reindex", .reindex, "@reindex — Refresh App Discovery", "Refresh application and Steam indexes", "arrow.trianglehead.clockwise"),
			("internal:recent", "recent", .searchInternal("recent"), "@recent — Recent Launches", "Reopen recently used apps, files, folders or Steam games", "clock.arrow.circlepath"),
			("internal:frequent", "frequent", .searchInternal("frequent"), "@frequent — Frequent Targets", "Find launch or shell history by number of uses", "clock.arrow.circlepath"),
			("internal:workflow", "workflow", .searchInternal("workflow"), "@workflow — Find Workflows", "Search and run workflows or preview their steps", "flowchart"),
			("internal:prefs", "prefs", .openSettings(.general), "@prefs — Settings", "Open General or type a tab name", "gearshape"),
			("internal:procs", "procs", .searchInternal("procs"), "@procs — Running Apps and Jobs", "List running apps and shell jobs", "list.bullet"),
			("internal:process", "process", .searchInternal("process"), "@process — System Processes", "Inspect processes by name, PID or executable path", "cpu"),
			("internal:hide", "hide-others", .hideOthers, "@hide-others — Hide Other Apps", "Keep the app that was frontmost when the launcher opened", "eye.slash"),
			("internal:kill", "kill-all", .killAll, "@kill-all — Quit Tracked Apps", "Review apps started by Riff-Raff before force quitting", "exclamationmark.octagon"),
			("internal:quit", "quit", .quitApp, "@quit — Quit Riff-Raff", "Quit Riff-Raff immediately", "power")
		] + (ConversionToolQuery.commands + DateCalculationQuery.commands + NetworkToolQuery.commands + SystemToolQuery.commands +
			TextToolQuery.commands + DeveloperToolQuery.commands).map { command in
			("internal:\(command.name)", command.name, .searchInternal(command.name),
			 "@\(command.name) — \(command.title)", command.hint, command.symbol)
		}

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

		return scored.sorted(by: LauncherItem.ranksBefore)
	}

	private func utilityItems(for query: String) -> [LauncherItem] {
		let catalog: [(id: String, action: UtilityAction, title: String, subtitle: String, symbol: String, aliases: [String])] = [
			("util:help", .openHelp, "Riff-Raff Help", "Open the user guide and keyboard shortcuts (@help)", "questionmark.circle", ["help", "guide", "manual"]),
			("util:settings", .openSettings(.general), "Riff-Raff Settings", "Configure hotkeys, keywords, and commands (⌘,)", "gearshape", ["settings", "preferences", "config"]),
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
				icon: icon,
				matchClass: FuzzyMatcher.matchClass(for: score)
			)
		}
	}

	private func mergeAndSort(_ primary: [LauncherItem], _ secondary: [LauncherItem], limit: Int) -> [LauncherItem] {
		var byID: [String: LauncherItem] = [:]
		for item in primary + secondary {
			if let existing = byID[item.id] {
				if LauncherItem.ranksBefore(item, existing) {
					byID[item.id] = item
				}
			} else {
				byID[item.id] = item
			}
		}
		return Array(byID.values.sorted(by: LauncherItem.ranksBefore).prefix(limit))
	}
}
