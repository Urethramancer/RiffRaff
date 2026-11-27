import AppKit
import Foundation
import UniformTypeIdentifiers

/// Resolves typed filesystem paths and provides Tab-completion and directory browsing.
final class PathBrowserService {
	struct ResolvedPath: Equatable {
		let directoryURL: URL
		let filterPrefix: String
		let exactDirectoryURL: URL?
	}

	private let usageTracker: UsageTracker

	init(usageTracker: UsageTracker) {
		self.usageTracker = usageTracker
	}

	static func looksLikePath(_ input: String) -> Bool {
		let trimmed = input.trimmingCharacters(in: .whitespaces)
		return trimmed.hasPrefix("/")
			|| trimmed.hasPrefix("~")
			|| trimmed.hasPrefix("./")
			|| trimmed.hasPrefix("../")
	}

	static func resolvePartialPath(_ input: String, fileManager: FileManager = .default) -> ResolvedPath {
		let trimmed = input.trimmingCharacters(in: .whitespaces)
		let homePath = fileManager.homeDirectoryForCurrentUser.path

		var expanded: String
		if trimmed == "~" {
			expanded = homePath + "/"
		} else if trimmed.hasPrefix("~/") {
			expanded = homePath + String(trimmed.dropFirst(1))
		} else if trimmed.hasPrefix("./") {
			expanded = fileManager.currentDirectoryPath + "/" + String(trimmed.dropFirst(2))
		} else if trimmed.hasPrefix("../") {
			let parent = URL(fileURLWithPath: fileManager.currentDirectoryPath).deletingLastPathComponent().path
			expanded = parent + "/" + String(trimmed.dropFirst(3))
		} else {
			expanded = trimmed
		}

		// Collapse duplicate slashes
		while expanded.contains("//") {
			expanded = expanded.replacingOccurrences(of: "//", with: "/")
		}

		if expanded.hasSuffix("/") {
			let dirURL = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
			return ResolvedPath(directoryURL: dirURL, filterPrefix: "", exactDirectoryURL: dirURL)
		}

		let rawURL = URL(fileURLWithPath: expanded)
		var isDir: ObjCBool = false
		let existsAsDir = fileManager.fileExists(atPath: rawURL.path, isDirectory: &isDir) && isDir.boolValue
		let parentURL = rawURL.deletingLastPathComponent().standardizedFileURL
		let prefix = rawURL.lastPathComponent

		return ResolvedPath(
			directoryURL: parentURL,
			filterPrefix: prefix,
			exactDirectoryURL: existsAsDir ? rawURL.standardizedFileURL : nil
		)
	}

	/// Returns launcher items for the directory and prefix represented by `input`.
	func browse(input: String, limit: Int = 30) -> [LauncherItem] {
		let resolved = Self.resolvePartialPath(input)
		let fm = FileManager.default
		var items: [LauncherItem] = []

		// When the typed path exactly names a directory (without trailing '/'), surface it first
		// so its summary and build commands appear immediately in the micro-sidebar.
		if let exactDir = resolved.exactDirectoryURL, !resolved.filterPrefix.isEmpty {
			items.append(makeItem(for: exactDir, isDirectory: true, score: 1500.0))
		}

		let showHidden = resolved.filterPrefix.hasPrefix(".")
		let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentTypeKey]
		let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]

		guard let children = try? fm.contentsOfDirectory(
			at: resolved.directoryURL,
			includingPropertiesForKeys: keys,
			options: options
		) else {
			return items
		}

		var childItems: [LauncherItem] = []
		let now = Date()
		for childURL in children {
			let standardized = childURL.standardizedFileURL
			if standardized == resolved.exactDirectoryURL {
				continue
			}

			let name = standardized.lastPathComponent
			let baseScore: Double
			if resolved.filterPrefix.isEmpty {
				baseScore = 500.0
			} else if let fuzzy = FuzzyMatcher.score(query: resolved.filterPrefix, candidate: name) {
				baseScore = fuzzy
			} else {
				continue
			}

			let values = try? standardized.resourceValues(forKeys: Set(keys))
			let isPackage = values?.isPackage ?? false
			let isDir = (values?.isDirectory ?? false) && !isPackage
			let score = baseScore + (isDir ? 30.0 : 0.0) + usageTracker.scoreBonus(for: standardized.path, now: now)

			childItems.append(
				makeItem(
					for: standardized,
					isDirectory: isDir,
					uti: values?.contentType?.identifier,
					score: score,
					matchClass: FuzzyMatcher.matchClass(for: baseScore)
				)
			)
		}

		childItems.sort(by: LauncherItem.ranksBefore)

		items.append(contentsOf: childItems)
		return Array(items.prefix(limit))
	}

	/// Computes the next input string when the user presses Tab in Path Mode.
	static func tabComplete(
		currentInput: String,
		selectedItem: LauncherItem?,
		fileManager: FileManager = .default
	) -> String? {
		if let selected = selectedItem, let url = selected.url {
			let isDir = (selected.kind == .directory)
			return formatInputPath(for: url, appendTrailingSlash: isDir, fileManager: fileManager)
		}

		let resolved = resolvePartialPath(currentInput, fileManager: fileManager)
		let showHidden = resolved.filterPrefix.hasPrefix(".")
		let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
		guard let children = try? fileManager.contentsOfDirectory(
			at: resolved.directoryURL,
			includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
			options: options
		) else {
			return nil
		}

		let matching = children.filter { url in
			resolved.filterPrefix.isEmpty || url.lastPathComponent.lowercased().hasPrefix(resolved.filterPrefix.lowercased())
		}
		guard !matching.isEmpty else { return nil }

		if matching.count == 1, let only = matching.first {
			let values = try? only.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
			let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
			return formatInputPath(for: only, appendTrailingSlash: isDir, fileManager: fileManager)
		}

		let names = matching.map { $0.lastPathComponent }
		let common = longestCommonPrefix(names)
		guard common.count > resolved.filterPrefix.count else { return nil }
		let targetURL = resolved.directoryURL.appendingPathComponent(common)
		return formatInputPath(for: targetURL, appendTrailingSlash: false, fileManager: fileManager)
	}

	/// Navigates up one path segment from `currentInput`.
	static func parentPathInput(for currentInput: String, fileManager: FileManager = .default) -> String? {
		let resolved = resolvePartialPath(currentInput, fileManager: fileManager)
		if !resolved.filterPrefix.isEmpty {
			return formatInputPath(for: resolved.directoryURL, appendTrailingSlash: true, fileManager: fileManager)
		}
		let parent = resolved.directoryURL.deletingLastPathComponent()
		guard parent.path != resolved.directoryURL.path else { return nil }
		return formatInputPath(for: parent, appendTrailingSlash: true, fileManager: fileManager)
	}

	static func formatInputPath(
		for url: URL,
		appendTrailingSlash: Bool,
		fileManager: FileManager = .default
	) -> String {
		let home = fileManager.homeDirectoryForCurrentUser.path
		var path = url.standardizedFileURL.path
		if path == home {
			path = "~"
		} else if path.hasPrefix(home + "/") {
			path = "~" + path.dropFirst(home.count)
		}
		if appendTrailingSlash && !path.hasSuffix("/") {
			path += "/"
		}
		return path
	}

	private static func longestCommonPrefix(_ strings: [String]) -> String {
		guard var prefix = strings.first else { return "" }
		for s in strings.dropFirst() {
			while !s.lowercased().hasPrefix(prefix.lowercased()) {
				prefix.removeLast()
				if prefix.isEmpty { return "" }
			}
		}
		return prefix
	}

	private func makeItem(for url: URL, isDirectory: Bool, uti: String? = nil, score: Double, matchClass: Int = 1) -> LauncherItem {
		let icon = NSWorkspace.shared.icon(forFile: url.path)
		icon.size = NSSize(width: 32, height: 32)
		let abbreviated = Self.formatInputPath(for: url, appendTrailingSlash: false)
		return LauncherItem(
			id: "path:\(url.path)",
			kind: isDirectory ? .directory : .file,
			title: url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent,
			subtitle: abbreviated,
			url: url,
			uti: uti,
			score: score,
			icon: icon,
			matchClass: matchClass
		)
	}
}
