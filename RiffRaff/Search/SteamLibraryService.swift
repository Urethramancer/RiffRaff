import AppKit
import Foundation

/// Discovered Steam game entry parsed from Steam's VDF/ACF library manifests.
nonisolated struct SteamGame: Identifiable, Equatable, Sendable {
	var id: String { appID }
	let appID: String
	let name: String
	let installDirURL: URL
	let appBundleURL: URL?

	var launchURL: URL? {
		URL(string: "steam://rungameid/\(appID)")
	}
}

/// Discovers installed Steam games across Steam library folders on macOS.
nonisolated enum SteamLibraryService {
	static func discoverGames(fileManager: FileManager = .default) -> [SteamGame] {
		let defaultSteamApps = FileManager.default.homeDirectoryForCurrentUser
			.appendingPathComponent("Library/Application Support/Steam/steamapps", isDirectory: true)
		let vdfURL = defaultSteamApps.appendingPathComponent("libraryfolders.vdf")

		var steamAppsDirs: [URL] = []
		if fileManager.fileExists(atPath: defaultSteamApps.path) {
			steamAppsDirs.append(defaultSteamApps)
		}

		if let vdfContents = try? String(contentsOf: vdfURL, encoding: .utf8) {
			for libraryPath in parseLibraryFoldersVDF(vdfContents) {
				let steamApps = URL(fileURLWithPath: libraryPath, isDirectory: true)
					.appendingPathComponent("steamapps", isDirectory: true)
				if fileManager.fileExists(atPath: steamApps.path),
				   !steamAppsDirs.contains(where: { $0.standardizedFileURL == steamApps.standardizedFileURL }) {
					steamAppsDirs.append(steamApps)
				}
			}
		}

		var games: [SteamGame] = []
		var seenAppIDs = Set<String>()

		for steamAppsDir in steamAppsDirs {
			guard let entries = try? fileManager.contentsOfDirectory(
				at: steamAppsDir,
				includingPropertiesForKeys: nil,
				options: [.skipsHiddenFiles]
			) else { continue }

			for entry in entries where entry.lastPathComponent.hasPrefix("appmanifest_") && entry.pathExtension == "acf" {
				guard let contents = try? String(contentsOf: entry, encoding: .utf8),
					  let parsed = parseAppManifestACF(contents),
					  !seenAppIDs.contains(parsed.appID) else { continue }

				// Skip Steamworks Common Redistributables / Proton tools without real games
				if parsed.appID == "228980" { continue }

				seenAppIDs.insert(parsed.appID)
				let installDirURL = steamAppsDir
					.appendingPathComponent("common", isDirectory: true)
					.appendingPathComponent(parsed.installDir, isDirectory: true)
				let appBundleURL = findAppBundle(in: installDirURL, fileManager: fileManager)

				games.append(
					SteamGame(
						appID: parsed.appID,
						name: parsed.name,
						installDirURL: installDirURL,
						appBundleURL: appBundleURL
					)
				)
			}
		}

		return games.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
	}

	static func parseLibraryFoldersVDF(_ contents: String) -> [String] {
		var paths: [String] = []
		let pattern = #""path"\s+"([^"]+)""#
		guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
		let range = NSRange(contents.startIndex..<contents.endIndex, in: contents)
		for match in regex.matches(in: contents, range: range) {
			if let pathRange = Range(match.range(at: 1), in: contents) {
				let raw = String(contents[pathRange]).replacingOccurrences(of: "\\\\", with: "\\")
				paths.append(raw)
			}
		}
		return paths
	}

	static func parseAppManifestACF(_ contents: String) -> (appID: String, name: String, installDir: String)? {
		func extractValue(for key: String) -> String? {
			let pattern = "\"\(NSRegularExpression.escapedPattern(for: key))\"\\s+\"([^\"]+)\""
			guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
				return nil
			}
			let range = NSRange(contents.startIndex..<contents.endIndex, in: contents)
			guard let match = regex.firstMatch(in: contents, range: range),
				  let valueRange = Range(match.range(at: 1), in: contents) else {
				return nil
			}
			return String(contents[valueRange])
		}

		guard let appID = extractValue(for: "appid"),
			  let name = extractValue(for: "name"),
			  let installDir = extractValue(for: "installdir") else {
			return nil
		}
		return (appID, name, installDir)
	}

	private static func findAppBundle(in installDirURL: URL, fileManager: FileManager) -> URL? {
		guard let items = try? fileManager.contentsOfDirectory(
			at: installDirURL,
			includingPropertiesForKeys: nil,
			options: [.skipsHiddenFiles]
		) else { return nil }
		return items.first { $0.pathExtension.caseInsensitiveCompare("app") == .orderedSame }
	}
}
