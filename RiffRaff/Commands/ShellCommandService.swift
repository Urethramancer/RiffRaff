import Foundation

/// Discovers executables across `PATH` directories and provides Bash/Zsh-style Tab completion for `!` commands.
enum ShellCommandService {
	/// Scans `pathDirectories` in order and returns unique executable command names, sorted alphabetically.
	nonisolated static func availableExecutables(
		in pathDirectories: [String],
		fileManager: FileManager = .default
	) -> [String] {
		var seen = Set<String>()
		var commands: [String] = []

		for directory in pathDirectories {
			let expandedDir = NSString(string: directory).expandingTildeInPath
			var isDir: ObjCBool = false
			guard fileManager.fileExists(atPath: expandedDir, isDirectory: &isDir), isDir.boolValue else {
				continue
			}
			guard let entries = try? fileManager.contentsOfDirectory(atPath: expandedDir) else {
				continue
			}

			for entry in entries {
				guard !entry.hasPrefix("."), !seen.contains(entry) else { continue }
				let fullPath = (expandedDir as NSString).appendingPathComponent(entry)
				var entryIsDir: ObjCBool = false
				guard fileManager.fileExists(atPath: fullPath, isDirectory: &entryIsDir), !entryIsDir.boolValue else {
					continue
				}
				guard fileManager.isExecutableFile(atPath: fullPath) else { continue }
				seen.insert(entry)
				commands.append(entry)
			}
		}

		return commands.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
	}

	/// Returns executables matching `prefix`, prioritising exact-case prefix matches.
	nonisolated static func matchingExecutables(
		prefix: String,
		in pathDirectories: [String],
		limit: Int = 25,
		fileManager: FileManager = .default
	) -> [String] {
		let all = availableExecutables(in: pathDirectories, fileManager: fileManager)
		guard !prefix.isEmpty else {
			return Array(all.prefix(limit))
		}

		let exactPrefix = all.filter { $0.hasPrefix(prefix) }
		if !exactPrefix.isEmpty {
			return Array(exactPrefix.prefix(limit))
		}

		let lowerPrefix = prefix.lowercased()
		let caseInsensitive = all.filter { $0.lowercased().hasPrefix(lowerPrefix) }
		return Array(caseInsensitive.prefix(limit))
	}

	/// Computes the next input string when the user presses Tab on a `!` command before any arguments.
	nonisolated static func tabComplete(
		currentInput: String,
		pathDirectories: [String],
		selectedItem: LauncherItem? = nil,
		fileManager: FileManager = .default
	) -> String? {
		let trimmedLeft = String(currentInput.drop(while: { $0.isWhitespace }))
		guard trimmedLeft.hasPrefix("!") else { return nil }

		let rawAfterBang = String(trimmedLeft.dropFirst())
		// Only complete the first command token before any whitespace/arguments.
		guard !rawAfterBang.contains(where: { $0.isWhitespace }) else { return nil }

		let matches = matchingExecutables(
			prefix: rawAfterBang,
			in: pathDirectories,
			limit: 500,
			fileManager: fileManager
		)

		if matches.count == 1, let only = matches.first {
			return "!\(only) "
		}

		if matches.count > 1 {
			let common = longestCommonPrefix(matches)
			if common.count > rawAfterBang.count {
				return "!\(common)"
			}
		}

		if let selectedItem, case .shellCommand(let cmd) = selectedItem.kind {
			let trimmedCmd = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmedCmd.isEmpty && !trimmedCmd.contains(where: { $0.isWhitespace }) && trimmedCmd != rawAfterBang {
				return "!\(trimmedCmd) "
			}
		}

		return nil
	}

	private nonisolated static func longestCommonPrefix(_ strings: [String]) -> String {
		guard var prefix = strings.first else { return "" }
		for candidate in strings.dropFirst() {
			while !candidate.hasPrefix(prefix) {
				prefix.removeLast()
				if prefix.isEmpty { return "" }
			}
		}
		return prefix
	}
}
