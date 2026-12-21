import AppKit
import Foundation
import UniformTypeIdentifiers

/// Indexes installed applications and performs debounced Spotlight filetype queries.
final class SpotlightSearchService {
	struct AppEntry {
		let url: URL
		let name: String
		let aliases: [String]
		let icon: NSImage
	}

	private(set) var applications: [AppEntry] = []
	private(set) var steamGames: [SteamGame] = []
	private var directoryApplications: [AppEntry] = []
	private var metadataApplications: [AppEntry] = []
	private var applicationScanID = UUID()
	private var steamScanID = UUID()
	private var activeFileQuery: NSMetadataQuery?
	private var activeAppQuery: NSMetadataQuery?
	private var fileObservers: [NSObjectProtocol] = []
	private var appObservers: [NSObjectProtocol] = []

	init(applicationDirectories: [String], includeSteamGames: Bool = true, scanSynchronously: Bool = false) {
		if scanSynchronously {
			scanApplicationDirectories(applicationDirectories)
			if includeSteamGames {
				steamGames = SteamLibraryService.discoverGames()
			}
		} else {
			scanApplicationDirectoriesAsync(applicationDirectories)
			scanSteamGamesAsync(enabled: includeSteamGames)
		}
		startApplicationMetadataRefresh()
	}

	deinit {
		stopFileQuery()
		stopAppQuery()
	}

	/// Synchronously scans standard application folders for immediate availability.
	func scanApplicationDirectories(_ directories: [String]) {
		let discovered = Self.discoverRawApplications(in: directories)
		directoryApplications = discovered
			.map { makeAppEntry(for: $0.url, name: $0.name, bundleAliases: $0.aliases) }
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
		mergeApplicationIndexes()
	}

	/// Scans application folders off the main thread and merges results without blocking startup.
	func scanApplicationDirectoriesAsync(_ directories: [String], onRefresh: (() -> Void)? = nil) {
		let scanID = UUID()
		applicationScanID = scanID
		Task { [weak self] in
			let discovered = await Task.detached(priority: .userInitiated) {
				Self.discoverRawApplications(in: directories)
			}.value
			guard let self, self.applicationScanID == scanID else { return }
			self.directoryApplications = discovered.map {
				self.makeAppEntry(for: $0.url, name: $0.name, bundleAliases: $0.aliases)
			}
			self.mergeApplicationIndexes()
			onRefresh?()
		}
	}

	func refreshApplicationMetadata(onRefresh: (() -> Void)? = nil) {
		startApplicationMetadataRefresh(onRefresh: onRefresh)
	}

	private func mergeApplicationIndexes() {
		var byPath = Dictionary(uniqueKeysWithValues: directoryApplications.map { ($0.url.path, $0) })
		for entry in metadataApplications {
			if let existing = byPath[entry.url.path] {
				let aliases = Self.deduplicateAliases(existing.aliases + entry.aliases, primaryName: existing.name)
				byPath[entry.url.path] = AppEntry(url: existing.url, name: existing.name, aliases: aliases, icon: existing.icon)
			} else {
				byPath[entry.url.path] = entry
			}
		}
		applications = byPath.values.sorted { ShellCommandService.namePrecedes($0.name, $1.name) }
	}

	nonisolated private static func discoverRawApplications(
		in directories: [String]
	) -> [(url: URL, name: String, aliases: [String])] {
		let fm = FileManager.default
		var seen = Set<URL>()
		var results: [(url: URL, name: String, aliases: [String])] = []

		for rawDir in directories {
			let expanded = NSString(string: rawDir).expandingTildeInPath
			let dirURL = URL(fileURLWithPath: expanded, isDirectory: true)
			guard let enumerator = fm.enumerator(
				at: dirURL,
				includingPropertiesForKeys: [.isDirectoryKey],
				options: [.skipsHiddenFiles, .skipsPackageDescendants]
			) else {
				continue
			}

			for case let itemURL as URL in enumerator {
				if itemURL.pathExtension.lowercased() == "app" {
					let standardized = itemURL.standardizedFileURL
					if seen.insert(standardized).inserted {
						let display = fm.displayName(atPath: standardized.path)
							.replacingOccurrences(of: ".app", with: "")
						let bundleAliases = extractBundleAliases(infoDictionary: Bundle(url: standardized)?.infoDictionary)
						results.append((url: standardized, name: display, aliases: bundleAliases))
					}
					enumerator.skipDescendants()
				}
			}
		}

		return results
	}

	/// Scans Steam library manifests off the main thread.
	func scanSteamGamesAsync(enabled: Bool, onRefresh: (() -> Void)? = nil) {
		let scanID = UUID()
		steamScanID = scanID
		guard enabled else {
			steamGames = []
			onRefresh?()
			return
		}
		Task { [weak self] in
			let discovered = await Task.detached(priority: .utility) {
				SteamLibraryService.discoverGames()
			}.value
			guard let self, self.steamScanID == scanID else { return }
			self.steamGames = discovered
			onRefresh?()
		}
	}

	/// Matches cached applications and Steam games using `FuzzyMatcher` + `UsageTracker`.
	func searchApplications(
		query: String,
		usageTracker: UsageTracker,
		limit: Int,
		excludedPatterns: [String] = [],
		includeExcluded: Bool = false
	) -> [LauncherItem] {
		Self.rankApplications(applications, steamGames: steamGames, query: query, usageTracker: usageTracker,
			limit: limit, excludedPatterns: excludedPatterns, includeExcluded: includeExcluded)
	}

	static func rankApplications(
		_ applications: [AppEntry], steamGames: [SteamGame], query: String, usageTracker: UsageTracker,
		limit: Int, excludedPatterns: [String] = [], includeExcluded: Bool = false
	) -> [LauncherItem] {
		guard limit > 0 else { return [] }
		var applicationsByPath: [String: LauncherItem] = [:]
		let now = Date()
		let exclusionMatcher = PathExclusionMatcher.compile(excludedPatterns)

		for app in applications {
			let excluded = exclusionMatcher.matches(path: app.url.path)
			if excluded && !includeExcluded {
				continue
			}

			let primaryScore = FuzzyMatcher.score(query: query, candidate: app.name)
			var bestScore = primaryScore
			var aliasMatch: String?
			let aliases = app.aliases.count > 1 ? app.aliases.sorted() : app.aliases
			for alias in aliases {
				guard let aliasScore = FuzzyMatcher.score(query: query, candidate: alias) else { continue }
				let shouldUseAlias: Bool
				if let currentBest = bestScore {
					if let primaryScore, aliasMatch == nil {
						let aliasClass = FuzzyMatcher.matchClass(for: aliasScore)
						let primaryClass = FuzzyMatcher.matchClass(for: primaryScore)
						shouldUseAlias = aliasClass > primaryClass
							|| (aliasClass == primaryClass && aliasScore > primaryScore + 25.0)
					} else {
						shouldUseAlias = aliasScore > currentBest
					}
				} else {
					shouldUseAlias = true
				}
				if shouldUseAlias {
					bestScore = aliasScore
					aliasMatch = alias
				}
			}
			guard let baseScore = bestScore else { continue }
			let matchLabel = aliasMatch.map { "Alias: \($0)  •  " } ?? (FuzzyMatcher.isAcronym(baseScore) ? "Acronym  •  " : "")
			let penalty = excluded ? -90.0 : 0.0
			let totalScore = baseScore + 18.0 + usageTracker.scoreBonus(for: app.url.path, now: now) + penalty
			applicationsByPath[app.url.standardizedFileURL.path] = LauncherItem(
				id: "app:\(app.url.path)",
				kind: .application,
				title: app.name,
				subtitle: matchLabel + app.url.path,
				url: app.url,
				uti: UTType.applicationBundle.identifier,
				score: totalScore,
				icon: app.icon,
				isExcluded: excluded,
				matchClass: FuzzyMatcher.matchClass(for: baseScore)
			)
		}

		var gameMatches: [LauncherItem] = []
		for game in steamGames {
			let excluded = exclusionMatcher.matches(path: game.installDirURL.path)
			guard includeExcluded || !excluded, let url = game.launchURL else { continue }
			let bundleMatch = game.appBundleURL.flatMap { applicationsByPath[$0.standardizedFileURL.path] }
			let titleScore = FuzzyMatcher.score(query: query, candidate: game.name)
			guard bundleMatch != nil || titleScore != nil else { continue }

			let score = titleScore.map { $0 + 12 + usageTracker.scoreBonus(for: url.absoluteString, now: now) + (excluded ? -90 : 0) }
			let matchClass = titleScore.map(FuzzyMatcher.matchClass(for:)) ?? 0
			let useBundleMatch = bundleMatch.map {
				$0.matchClass > matchClass || ($0.matchClass == matchClass && $0.score > (score ?? 0))
			} ?? false
			if let bundle = game.appBundleURL {
				applicationsByPath.removeValue(forKey: bundle.standardizedFileURL.path)
			}
			gameMatches.append(makeSteamItem(game, url: url, score: useBundleMatch ? bundleMatch?.score ?? 0 : score ?? 0,
				matchClass: useBundleMatch ? bundleMatch?.matchClass ?? matchClass : matchClass, excluded: excluded))
		}

		return Array((Array(applicationsByPath.values) + gameMatches).sorted(by: LauncherItem.ranksBefore).prefix(limit))
	}

	static func makeSteamItem(
		_ game: SteamGame, url: URL, score: Double = 0, matchClass: Int = 1, excluded: Bool = false
	) -> LauncherItem {
		let icon = game.appBundleURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
			?? NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil) ?? NSImage()
		icon.size = NSSize(width: 32, height: 32)
		return LauncherItem(id: "steam:\(game.appID)", kind: .steamGame(appID: game.appID), title: game.name,
			subtitle: "Steam Game  •  \(game.installDirURL.lastPathComponent)", url: url, uti: nil,
			score: score, icon: icon, isExcluded: excluded, matchClass: matchClass)
	}

	/// Performs an asynchronous Spotlight search for non-application files and directories.
	func searchSpotlightFiles(
		query: String,
		usageTracker: UsageTracker,
		limit: Int,
		excludedPatterns: [String] = [],
		includeExcluded: Bool = false,
		completion: @escaping ([LauncherItem]) -> Void
	) {
		stopFileQuery()

		let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard trimmed.count >= 2 else {
			completion([])
			return
		}

		let mdQuery = NSMetadataQuery()
		mdQuery.searchScopes = [NSMetadataQueryUserHomeScope]
		mdQuery.predicate = Self.buildSpotlightFilePredicate(for: trimmed)
		mdQuery.sortDescriptors = [
			NSSortDescriptor(key: kMDItemLastUsedDate as String, ascending: false),
			NSSortDescriptor(key: kMDItemFSContentChangeDate as String, ascending: false)
		]

		let finishObserver = NotificationCenter.default.addObserver(
			forName: .NSMetadataQueryDidFinishGathering,
			object: mdQuery,
			queue: .main
		) { [weak self, weak mdQuery] _ in
			guard let self, let mdQuery, self.activeFileQuery === mdQuery else { return }
			mdQuery.disableUpdates()
			let results = self.collectFileResults(
				from: mdQuery,
				query: trimmed,
				usageTracker: usageTracker,
				limit: limit,
				excludedPatterns: excludedPatterns,
				includeExcluded: includeExcluded
			)
			self.stopFileQuery()
			completion(results)
		}

		fileObservers = [finishObserver]
		activeFileQuery = mdQuery
		if !mdQuery.start() {
			stopFileQuery()
			completion([])
		}
	}

	func stopFileQuery() {
		activeFileQuery?.stop()
		activeFileQuery = nil
		for observer in fileObservers {
			NotificationCenter.default.removeObserver(observer)
		}
		fileObservers.removeAll()
	}

	private func stopAppQuery() {
		activeAppQuery?.stop()
		activeAppQuery = nil
		for observer in appObservers {
			NotificationCenter.default.removeObserver(observer)
		}
		appObservers.removeAll()
	}

	private func startApplicationMetadataRefresh(onRefresh: (() -> Void)? = nil) {
		stopAppQuery()
		let mdQuery = NSMetadataQuery()
		mdQuery.searchScopes = [NSMetadataQueryLocalComputerScope]
		mdQuery.predicate = NSPredicate(format: "kMDItemContentTypeTree == %@", UTType.applicationBundle.identifier)

		let observer = NotificationCenter.default.addObserver(
			forName: .NSMetadataQueryDidFinishGathering,
			object: mdQuery,
			queue: .main
		) { [weak self, weak mdQuery] _ in
			guard let self, let mdQuery, self.activeAppQuery === mdQuery else { return }
			mdQuery.disableUpdates()
			self.mergeApplications(from: mdQuery)
			self.stopAppQuery()
			onRefresh?()
		}

		appObservers = [observer]
		activeAppQuery = mdQuery
		if !mdQuery.start() {
			stopAppQuery()
			onRefresh?()
		}
	}

	private func mergeApplications(from mdQuery: NSMetadataQuery) {
		var byPath: [String: AppEntry] = [:]

		let count = mdQuery.resultCount
		for idx in 0..<count {
			guard let item = mdQuery.result(at: idx) as? NSMetadataItem,
				  let path = item.value(forAttribute: kMDItemPath as String) as? String else {
				continue
			}
			// Skip internal helper bundles nested inside another .app or Xcode developer directories unless top-level
			if path.contains(".app/Contents/") || path.contains("/Library/Developer/CoreSimulator/") {
				continue
			}
			let url = URL(fileURLWithPath: path).standardizedFileURL
			let mdAliases = Self.extractMetadataAliases(from: item)
			if let existing = byPath[url.path] {
				if !mdAliases.isEmpty {
					let merged = Self.deduplicateAliases(existing.aliases + mdAliases, primaryName: existing.name)
					byPath[url.path] = AppEntry(url: existing.url, name: existing.name, aliases: merged, icon: existing.icon)
				}
			} else {
				byPath[url.path] = makeAppEntry(for: url, extraAliases: mdAliases)
			}
		}

		metadataApplications = Array(byPath.values)
		mergeApplicationIndexes()
	}

	private func collectFileResults(
		from mdQuery: NSMetadataQuery,
		query: String,
		usageTracker: UsageTracker,
		limit: Int,
		excludedPatterns: [String],
		includeExcluded: Bool
	) -> [LauncherItem] {
		let now = Date()
		let exclusionMatcher = PathExclusionMatcher.compile(excludedPatterns)
		var items: [LauncherItem] = []
		let maxInspect = min(mdQuery.resultCount, 120)

		for idx in 0..<maxInspect {
			guard let mdItem = mdQuery.result(at: idx) as? NSMetadataItem,
				  let path = mdItem.value(forAttribute: kMDItemPath as String) as? String else {
				continue
			}
			if shouldSkipSpotlightPath(path) {
				continue
			}

			let excluded = exclusionMatcher.matches(path: path)
			if excluded && !includeExcluded {
				continue
			}

			let url = URL(fileURLWithPath: path)
			let displayName = (mdItem.value(forAttribute: kMDItemDisplayName as String) as? String)
				?? url.lastPathComponent
			guard let fuzzy = FuzzyMatcher.score(query: query, candidate: displayName) else {
				continue
			}

			let contentType = mdItem.value(forAttribute: kMDItemContentType as String) as? String
			let isDirectory = (contentType == UTType.folder.identifier) || ((try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false)

			// Slightly favour applications over general files when scores tie, while still surfacing exact file hits
			let score = fuzzy + usageTracker.scoreBonus(for: path, now: now) + (excluded ? -90.0 : 0.0)
			let icon = NSWorkspace.shared.icon(forFile: path)
			icon.size = NSSize(width: 32, height: 32)

			items.append(
				LauncherItem(
					id: "file:\(path)",
					kind: isDirectory ? .directory : .file,
					title: displayName,
					subtitle: (FuzzyMatcher.isAcronym(fuzzy) ? "Acronym  •  " : "") + abbreviateHome(path),
					url: url,
					uti: contentType,
					score: score,
					icon: icon,
					isExcluded: excluded,
					matchClass: FuzzyMatcher.matchClass(for: fuzzy)
				)
			)
		}

		items.sort(by: LauncherItem.ranksBefore)
		return Array(items.prefix(max(0, limit)))
	}

	private func makeAppEntry(
		for url: URL,
		name: String? = nil,
		bundleAliases: [String]? = nil,
		extraAliases: [String] = []
	) -> AppEntry {
		let display = name ?? FileManager.default.displayName(atPath: url.path)
			.replacingOccurrences(of: ".app", with: "")
		let resolvedBundleAliases = bundleAliases ?? Self.extractBundleAliases(infoDictionary: Bundle(url: url)?.infoDictionary)
		let aliases = Self.deduplicateAliases(resolvedBundleAliases + extraAliases, primaryName: display)
		let icon = NSWorkspace.shared.icon(forFile: url.path)
		icon.size = NSSize(width: 32, height: 32)
		return AppEntry(url: url, name: display, aliases: aliases, icon: icon)
	}

	nonisolated private static let genericBundleIDComponents: Set<String> = [
		"app", "application", "desktop", "mac", "macos", "osx",
		"client", "launcher", "main", "gui", "electron", "helper", "agent"
	]

	nonisolated private static let genericURLSchemes: Set<String> = [
		"http", "https", "file", "ftp", "mailto", "about", "data", "javascript", "app"
	]

	nonisolated static func extractBundleAliases(infoDictionary: [String: Any]?) -> [String] {
		guard let info = infoDictionary else { return [] }
		var aliases: [String] = []

		for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"] {
			if let value = info[key] as? String, !value.isEmpty {
				aliases.append(value)
			}
		}

		if let bundleID = info["CFBundleIdentifier"] as? String,
		   let lastComponent = bundleID.split(separator: ".").last {
			let component = String(lastComponent)
			if !genericBundleIDComponents.contains(component.lowercased()) {
				aliases.append(component)
			}
		}

		if let urlTypes = info["CFBundleURLTypes"] as? [[String: Any]] {
			for entry in urlTypes {
				if let schemes = entry["CFBundleURLSchemes"] as? [String] {
					aliases.append(contentsOf: schemes.filter { !genericURLSchemes.contains($0.lowercased()) })
				}
			}
		}

		return aliases
	}

	private static func extractMetadataAliases(from item: NSMetadataItem) -> [String] {
		var aliases: [String] = []
		if let altNames = item.value(forAttribute: "kMDItemAlternateNames") as? [String] {
			aliases.append(contentsOf: altNames)
		}
		if let keywords = item.value(forAttribute: kMDItemKeywords as String) as? [String] {
			aliases.append(contentsOf: keywords)
		}
		return aliases
	}

	private static func deduplicateAliases(_ raw: [String], primaryName: String) -> [String] {
		var seen = Set<String>([primaryName.lowercased()])
		var result: [String] = []
		for candidate in raw {
			let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
			guard trimmed.count >= 2 else { continue }
			let key = trimmed.lowercased()
			if seen.insert(key).inserted {
				result.append(trimmed)
			}
		}
		return result
	}

	private func shouldSkipSpotlightPath(_ path: String) -> Bool {
		let noisyFragments = [
			"/Library/Caches/",
			"/Library/Logs/",
			"/Library/Saved Application State/",
			"/Library/Application Support/CrashReporter/",
			"/.git/",
			"/node_modules/",
			"/.build/"
		]
		return noisyFragments.contains { path.contains($0) }
	}

	/// Builds a tokenised Spotlight predicate so multi-word queries match non-contiguous filename parts.
	nonisolated static func buildSpotlightFilePredicate(for query: String) -> NSPredicate {
		let tokens = query
			.split(whereSeparator: { $0.isWhitespace })
			.map { "*\(escapeSpotlightWildcards(String($0)))*" }

		var subpredicates: [NSPredicate] = tokens.map { pattern in
			NSPredicate(
				format: "kMDItemDisplayName LIKE[cd] %@ OR kMDItemFSName LIKE[cd] %@",
				pattern,
				pattern
			)
		}
		subpredicates.append(
			NSPredicate(format: "kMDItemContentTypeTree != %@", UTType.applicationBundle.identifier)
		)
		return NSCompoundPredicate(andPredicateWithSubpredicates: subpredicates)
	}

	nonisolated private static func escapeSpotlightWildcards(_ input: String) -> String {
		input
			.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "*", with: "\\*")
			.replacingOccurrences(of: "?", with: "\\?")
	}

	private func abbreviateHome(_ path: String) -> String {
		let home = FileManager.default.homeDirectoryForCurrentUser.path
		if path.hasPrefix(home) {
			return "~" + path.dropFirst(home.count)
		}
		return path
	}
}
