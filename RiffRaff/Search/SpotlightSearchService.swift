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
		applications = discovered
			.map { makeAppEntry(for: $0.url, name: $0.name, bundleAliases: $0.aliases) }
			.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}

	/// Scans application folders off the main thread and merges results without blocking startup.
	func scanApplicationDirectoriesAsync(_ directories: [String]) {
		Task { [weak self] in
			let discovered = await Task.detached(priority: .userInitiated) {
				Self.discoverRawApplications(in: directories)
			}.value
			guard let self else { return }
			var byPath: [String: AppEntry] = Dictionary(
				uniqueKeysWithValues: self.applications.map { ($0.url.path, $0) }
			)
			for raw in discovered where byPath[raw.url.path] == nil {
				byPath[raw.url.path] = self.makeAppEntry(for: raw.url, name: raw.name, bundleAliases: raw.aliases)
			}
			self.applications = byPath.values.sorted {
				$0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
			}
		}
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
	func scanSteamGamesAsync(enabled: Bool) {
		guard enabled else {
			steamGames = []
			return
		}
		Task { [weak self] in
			let discovered = await Task.detached(priority: .utility) {
				SteamLibraryService.discoverGames()
			}.value
			guard let self else { return }
			self.steamGames = discovered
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
		var matches: [LauncherItem] = []
		matches.reserveCapacity(limit)

		for app in applications {
			let excluded = PathExclusionMatcher.matches(path: app.url.path, patterns: excludedPatterns)
			if excluded && !includeExcluded {
				continue
			}

			var bestScore = FuzzyMatcher.score(query: query, candidate: app.name)
			for alias in app.aliases {
				if let aliasScore = FuzzyMatcher.score(query: query, candidate: alias) {
					let weighted = aliasScore * 0.94
					if bestScore == nil || weighted > bestScore! {
						bestScore = weighted
					}
				}
			}
			guard let baseScore = bestScore else { continue }
			// Prioritise applications over general Spotlight files/directories
			let penalty = excluded ? -90.0 : 0.0
			let totalScore = baseScore + 180.0 + usageTracker.scoreBonus(for: app.url.path) + penalty
			matches.append(
				LauncherItem(
					id: "app:\(app.url.path)",
					kind: .application,
					title: app.name,
					subtitle: app.url.path,
					url: app.url,
					uti: UTType.applicationBundle.identifier,
					score: totalScore,
					icon: app.icon,
					isExcluded: excluded
				)
			)
		}

		for game in steamGames {
			let excluded = PathExclusionMatcher.matches(path: game.installDirURL.path, patterns: excludedPatterns)
			if excluded && !includeExcluded {
				continue
			}
			guard let baseScore = FuzzyMatcher.score(query: query, candidate: game.name) else { continue }
			let icon: NSImage
			if let appURL = game.appBundleURL {
				icon = NSWorkspace.shared.icon(forFile: appURL.path)
			} else {
				icon = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil) ?? NSImage()
			}
			icon.size = NSSize(width: 32, height: 32)
			let launchKey = game.launchURL?.absoluteString ?? "steam:\(game.appID)"
			let totalScore = baseScore + 165.0 + usageTracker.scoreBonus(for: launchKey) + (excluded ? -90.0 : 0.0)
			matches.append(
				LauncherItem(
					id: "steam:\(game.appID)",
					kind: .steamGame(appID: game.appID),
					title: game.name,
					subtitle: "Steam Game  •  \(game.installDirURL.lastPathComponent)",
					url: game.launchURL,
					uti: nil,
					score: totalScore,
					icon: icon,
					isExcluded: excluded
				)
			)
		}

		matches.sort { $0.score > $1.score }
		if matches.count > limit {
			return Array(matches.prefix(limit))
		}
		return matches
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
			guard let self, let mdQuery else { return }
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
		mdQuery.start()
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

	private func startApplicationMetadataRefresh() {
		let mdQuery = NSMetadataQuery()
		mdQuery.searchScopes = [NSMetadataQueryLocalComputerScope]
		mdQuery.predicate = NSPredicate(format: "kMDItemContentTypeTree == %@", UTType.applicationBundle.identifier)

		let observer = NotificationCenter.default.addObserver(
			forName: .NSMetadataQueryDidFinishGathering,
			object: mdQuery,
			queue: .main
		) { [weak self, weak mdQuery] _ in
			guard let self, let mdQuery else { return }
			mdQuery.disableUpdates()
			self.mergeApplications(from: mdQuery)
			self.stopAppQuery()
		}

		appObservers = [observer]
		activeAppQuery = mdQuery
		mdQuery.start()
	}

	private func mergeApplications(from mdQuery: NSMetadataQuery) {
		var byPath: [String: AppEntry] = Dictionary(
			uniqueKeysWithValues: applications.map { ($0.url.path, $0) }
		)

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

		applications = byPath.values.sorted {
			$0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
		}
	}

	private func collectFileResults(
		from mdQuery: NSMetadataQuery,
		query: String,
		usageTracker: UsageTracker,
		limit: Int,
		excludedPatterns: [String],
		includeExcluded: Bool
	) -> [LauncherItem] {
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

			let excluded = PathExclusionMatcher.matches(path: path, patterns: excludedPatterns)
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
			let score = (fuzzy * 0.88) + usageTracker.scoreBonus(for: path) + (excluded ? -90.0 : 0.0)
			let icon = NSWorkspace.shared.icon(forFile: path)
			icon.size = NSSize(width: 32, height: 32)

			items.append(
				LauncherItem(
					id: "file:\(path)",
					kind: isDirectory ? .directory : .file,
					title: displayName,
					subtitle: abbreviateHome(path),
					url: url,
					uti: contentType,
					score: score,
					icon: icon,
					isExcluded: excluded
				)
			)
		}

		items.sort { $0.score > $1.score }
		return Array(items.prefix(limit))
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
			aliases.append(String(lastComponent))
		}

		if let urlTypes = info["CFBundleURLTypes"] as? [[String: Any]] {
			for entry in urlTypes {
				if let schemes = entry["CFBundleURLSchemes"] as? [String] {
					aliases.append(contentsOf: schemes)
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
