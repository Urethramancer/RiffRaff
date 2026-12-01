import Foundation

/// Evaluates whether candidate file or application paths match user-configured exclusion patterns.
nonisolated enum PathExclusionMatcher {
	struct Compiled {
		private enum Rule {
			case substring(String)
			case glob(NSRegularExpression)
		}

		private let rules: [Rule]

		var isEmpty: Bool { rules.isEmpty }

		init(patterns: [String]) {
			var parsed: [Rule] = []
			parsed.reserveCapacity(patterns.count)
			for rawPattern in patterns {
				let pattern = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
				guard !pattern.isEmpty else { continue }

				let expanded = (pattern as NSString).expandingTildeInPath
				if expanded.contains("*") || expanded.contains("?") {
					if let regex = PathExclusionMatcher.compiledGlob(pattern: expanded) {
						parsed.append(.glob(regex))
					}
				} else {
					parsed.append(.substring(expanded))
				}
			}
			self.rules = parsed
		}

		func matches(path: String) -> Bool {
			guard !rules.isEmpty else { return false }
			let standardized = (path as NSString).standardizingPath
			var fullRange: NSRange?

			for rule in rules {
				switch rule {
				case .substring(let needle):
					if standardized.localizedCaseInsensitiveContains(needle) {
						return true
					}
				case .glob(let expression):
					let range = fullRange ?? NSRange(standardized.startIndex..<standardized.endIndex, in: standardized)
					fullRange = range
					if expression.firstMatch(in: standardized, range: range) != nil {
						return true
					}
				}
			}
			return false
		}
	}

	private static let regexCacheLock = NSLock()
	nonisolated(unsafe) private static var regexCache: [String: NSRegularExpression] = [:]

	static func compile(_ patterns: [String]) -> Compiled {
		Compiled(patterns: patterns)
	}

	static func matches(path: String, patterns: [String]) -> Bool {
		guard !patterns.isEmpty else { return false }
		return Compiled(patterns: patterns).matches(path: path)
	}

	private static func compiledGlob(pattern: String) -> NSRegularExpression? {
		regexCacheLock.lock()
		if let cached = regexCache[pattern] {
			regexCacheLock.unlock()
			return cached
		}
		regexCacheLock.unlock()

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
			return nil
		}
		regexCacheLock.lock()
		regexCache[pattern] = expression
		regexCacheLock.unlock()
		return expression
	}
}
