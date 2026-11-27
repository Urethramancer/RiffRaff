import AppKit
import UniformTypeIdentifiers

/// Resolves existing launch history entries to targets that are still available.
enum RecentLaunches {
	static func items(
		keys: [String], apps: [SpotlightSearchService.AppEntry], steamGames: [SteamGame],
		filter: String, limit: Int, excludedPatterns: [String], includeExcluded: Bool
	) -> [LauncherItem] {
		guard limit > 0 else { return [] }
		let appsByPath = Dictionary(uniqueKeysWithValues: apps.map { ($0.url.path, $0) })
		var gamesByKey: [String: SteamGame] = [:]
		for game in steamGames {
			let excluded = PathExclusionMatcher.matches(path: game.installDirURL.path, patterns: excludedPatterns)
			guard includeExcluded || !excluded, let url = game.launchURL else { continue }
			gamesByKey[url.absoluteString] = game
			if let bundle = game.appBundleURL {
				gamesByKey[bundle.standardizedFileURL.path] = game
			}
		}
		func matches(_ candidates: [String]) -> Bool {
			filter.isEmpty || candidates.contains { FuzzyMatcher.score(query: filter, candidate: $0) != nil }
		}

		var items: [LauncherItem] = []
		var seenGames = Set<String>()
		for key in keys {
			if let game = gamesByKey[key], let url = game.launchURL {
				let bundle = game.appBundleURL
				let aliases = bundle.flatMap { appsByPath[$0.path]?.aliases } ?? []
				let candidates = [game.name, game.installDirURL.lastPathComponent] + aliases
				guard matches(candidates), seenGames.insert(game.appID).inserted else { continue }
				let excluded = PathExclusionMatcher.matches(path: game.installDirURL.path, patterns: excludedPatterns)
				items.append(SpotlightSearchService.makeSteamItem(game, url: url, excluded: excluded))
			} else if key.hasPrefix("/") {
				let url = URL(fileURLWithPath: key)
				let indexed = appsByPath[key]
				let excluded = PathExclusionMatcher.matches(path: key, patterns: excludedPatterns)
				guard includeExcluded || !excluded,
					  matches([indexed?.name ?? url.lastPathComponent, key] + (indexed?.aliases ?? [])) else { continue }
				var isDirectory: ObjCBool = false
				guard FileManager.default.fileExists(atPath: key, isDirectory: &isDirectory) else { continue }
				let values = try? url.resourceValues(forKeys: [.isPackageKey, .contentTypeKey])
				let isApp = values?.contentType?.conforms(to: .applicationBundle) == true
				let kind: LauncherItemKind = isApp ? .application : isDirectory.boolValue && values?.isPackage != true ? .directory : .file
				items.append(LauncherItem(id: "recent:\(key)", kind: kind, title: indexed?.name ?? FileManager.default.displayName(atPath: key),
					subtitle: PathBrowserService.formatInputPath(for: url, appendTrailingSlash: false), url: url,
					uti: values?.contentType?.identifier, score: 0,
					icon: indexed?.icon ?? NSWorkspace.shared.icon(forFile: key), isExcluded: excluded))
			}
			if items.count == limit { break }
		}
		return items
	}
}
