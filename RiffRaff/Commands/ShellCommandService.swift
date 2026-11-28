import Foundation

/// Shares an asynchronously refreshed PATH index between suggestions and Tab completion.
final class ShellCommandService {
	nonisolated struct Executable: Sendable {
		let name: String
		let isSystem: Bool
		var url: URL? = nil
	}

	private var directories: [String]?
	private var executables: [Executable] = []
	private var refreshedAt: Date?
	private var generation = UUID()
	private(set) var isScanning = false

	func invalidate() {
		directories = nil
		executables = []
		refreshedAt = nil
		isScanning = false
		generation = UUID()
	}

	func index(for paths: [String], onRefresh: @escaping () -> Void) -> [Executable] {
		if directories != paths {
			invalidate()
			directories = paths
		}
		if !isScanning, refreshedAt.map({ Date().timeIntervalSince($0) >= 60 }) ?? true {
			isScanning = true
			let request = generation
			Task { [weak self] in
				let index = await Task.detached(priority: .utility) { Self.discover(in: paths) }.value
				guard let self, self.generation == request else { return }
				self.executables = index
				self.refreshedAt = Date()
				self.isScanning = false
				onRefresh()
			}
		}
		return executables
	}

	nonisolated static func discover(in paths: [String], fileManager: FileManager = .default) -> [Executable] {
		var seen = Set<String>()
		var commands: [Executable] = []
		let systemPaths: Set<String> = ["/bin", "/sbin", "/usr/bin", "/usr/sbin"]
		for path in paths {
			let directory = (path as NSString).expandingTildeInPath
			let isSystem = systemPaths.contains((directory as NSString).standardizingPath)
			guard let entries = try? fileManager.contentsOfDirectory(atPath: directory) else { continue }
			for entry in entries where !entry.hasPrefix(".") && !seen.contains(entry) {
				let fullPath = (directory as NSString).appendingPathComponent(entry)
				guard isExecutable(fullPath, fileManager: fileManager) else { continue }
				seen.insert(entry)
				commands.append(Executable(name: entry, isSystem: isSystem, url: URL(fileURLWithPath: fullPath)))
			}
		}
		return commands.sorted { namePrecedes($0.name, $1.name) }
	}

	nonisolated static func eligible(_ index: [Executable], prefix: String, mode: PathCompletionMode) -> [Executable] {
		let lower = prefix.lowercased()
		return index.filter {
			$0.name.lowercased().hasPrefix(lower)
				&& (mode != .hideSystemForShortPrefixes || prefix.count >= 3 || !$0.isSystem || $0.name == prefix)
		}
	}

	nonisolated static func ranked(
		_ matches: [Executable], prefix: String, mode: PathCompletionMode, scores: [String: Double]
	) -> [Executable] {
		matches.sorted { a, b in
			if (a.name == prefix) != (b.name == prefix) { return a.name == prefix }
			if mode == .preferNonSystem, a.isSystem != b.isSystem { return !a.isSystem }
			if a.name.hasPrefix(prefix) != b.name.hasPrefix(prefix) { return a.name.hasPrefix(prefix) }
			let aScore = scores[a.name, default: 0]
			let bScore = scores[b.name, default: 0]
			if aScore != bScore { return aScore > bScore }
			return namePrecedes(a.name, b.name)
		}
	}

	nonisolated static func namePrecedes(_ a: String, _ b: String) -> Bool {
		let comparison = a.localizedCaseInsensitiveCompare(b)
		return comparison == .orderedSame ? a < b : comparison == .orderedAscending
	}

	nonisolated static func availableExecutables(in paths: [String], fileManager: FileManager = .default) -> [String] {
		discover(in: paths, fileManager: fileManager).map(\.name)
	}

	nonisolated static func matchingExecutables(
		prefix: String, in paths: [String], limit: Int = 25, fileManager: FileManager = .default
	) -> [String] {
		let matches = eligible(discover(in: paths, fileManager: fileManager), prefix: prefix, mode: .fullPATH)
		return Array(ranked(matches, prefix: prefix, mode: .fullPATH, scores: [:]).prefix(limit).map(\.name))
	}

	nonisolated static func tabComplete(
		currentInput: String, pathDirectories: [String], selectedItem: LauncherItem? = nil, fileManager: FileManager = .default
	) -> String? {
		tabComplete(currentInput: currentInput, index: discover(in: pathDirectories, fileManager: fileManager),
			mode: .fullPATH, selectedItem: selectedItem)
	}

	nonisolated static func tabComplete(
		currentInput: String, index: [Executable], mode: PathCompletionMode, selectedItem: LauncherItem?
	) -> String? {
		let trimmed = currentInput.drop(while: { $0.isWhitespace })
		guard trimmed.first == "!" else { return nil }
		let prefix = String(trimmed.dropFirst())
		guard !prefix.contains(where: { $0.isWhitespace }) else { return nil }
		let matches = eligible(index, prefix: prefix, mode: mode).map(\.name)
		guard var common = matches.first else { return nil }
		if matches.count == 1 { return "!\(common) " }
		for match in matches.dropFirst() {
			while !match.hasPrefix(common) { common.removeLast() }
		}
		if common.count > prefix.count { return "!\(common)" }
		if let selectedItem, case .shellCommand(let name) = selectedItem.kind,
		   matches.contains(name), name != prefix {
			return "!\(name) "
		}
		if matches.contains(prefix) { return "!\(prefix) " }
		return nil
	}

	/// Formats a stored executable name for insertion into the command line.
	nonisolated static func historyCommand(for executable: String) -> String {
		let literal = executable.utf8.allSatisfy {
			(48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
		}
		return (literal && !executable.hasPrefix("-") ? executable : CommandRunnerService.shellQuote(executable)) + " "
	}

	/// Resolves a literal executable token without evaluating the shell command.
	nonisolated static func executableName(
		command: String, paths: [String], workingDirectory: URL, fileManager: FileManager = .default
	) -> String? {
		let trimmed = command.drop(while: { $0.isWhitespace })
		guard let first = trimmed.first else { return nil }
		let token: String
		if first == "'" || first == "\"" {
			let remainder = trimmed.dropFirst()
			guard let end = remainder.firstIndex(of: first) else { return nil }
			token = String(remainder[..<end])
		} else {
			token = String(trimmed.prefix { !$0.isWhitespace && !";|&<>".contains($0) })
		}
		guard !token.isEmpty, !token.contains("$"), !token.contains("`"), !token.contains("\\") else { return nil }
		if token.contains("/") {
			let expanded = (token as NSString).expandingTildeInPath
			let url = URL(fileURLWithPath: expanded, relativeTo: workingDirectory).standardizedFileURL
			return isExecutable(url.path, fileManager: fileManager) ? url.lastPathComponent : nil
		}
		for directory in paths {
			let url = URL(fileURLWithPath: directory, isDirectory: true, relativeTo: workingDirectory)
				.appendingPathComponent(token)
			if isExecutable(url.path, fileManager: fileManager) { return token }
		}
		return nil
	}

	private nonisolated static func isExecutable(_ path: String, fileManager: FileManager) -> Bool {
		var isDirectory: ObjCBool = false
		return fileManager.fileExists(atPath: path, isDirectory: &isDirectory)
			&& !isDirectory.boolValue && fileManager.isExecutableFile(atPath: path)
	}
}
