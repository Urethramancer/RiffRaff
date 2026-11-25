import Foundation

/// Evaluates whether candidate file or application paths match user-configured exclusion patterns.
nonisolated enum PathExclusionMatcher {
	static func matches(path: String, patterns: [String]) -> Bool {
		guard !patterns.isEmpty else { return false }
		let standardized = (path as NSString).standardizingPath

		for rawPattern in patterns {
			let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !pattern.isEmpty else { continue }

			let expanded = (pattern as NSString).expandingTildeInPath
			if expanded.contains("*") || expanded.contains("?") {
				if globMatches(path: standardized, pattern: expanded) {
					return true
				}
			} else if standardized.localizedCaseInsensitiveContains(expanded) {
				return true
			}
		}
		return false
	}

	private static func globMatches(path: String, pattern: String) -> Bool {
		var regex = "^"
		var index = pattern.startIndex
		while index < pattern.endIndex {
			let ch = pattern[index]
			if ch == "*" {
				let next = pattern.index(after: index)
				if next < pattern.endIndex && pattern[next] == "*" {
					let afterDouble = pattern.index(after: next)
					if afterDouble < pattern.endIndex && pattern[afterDouble] == "/" {
						regex += "(?:.*/)?"
						index = pattern.index(after: afterDouble)
						continue
					}
					regex += ".*"
					index = next
				} else {
					regex += "[^/]*"
				}
			} else if ch == "?" {
				regex += "[^/]"
			} else {
				regex += NSRegularExpression.escapedPattern(for: String(ch))
			}
			index = pattern.index(after: index)
		}
		regex += "$"

		guard let expression = try? NSRegularExpression(pattern: regex, options: [.caseInsensitive]) else {
			return false
		}
		let range = NSRange(path.startIndex..<path.endIndex, in: path)
		return expression.firstMatch(in: path, range: range) != nil
	}
}
