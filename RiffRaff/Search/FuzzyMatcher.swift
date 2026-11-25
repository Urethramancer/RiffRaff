import Foundation

/// Fast subsequence and boundary-aware fuzzy matcher for launcher queries.
nonisolated struct FuzzyMatcher {
	/// Scores `candidate` against `query`, returning `nil` when `query` is not a subsequence.
	static func score(query: String, candidate: String) -> Double? {
		let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedQuery.isEmpty else { return nil }

		let qChars = Array(trimmedQuery.lowercased())
		let cChars = Array(candidate)
		let cLower = Array(candidate.lowercased())

		guard qChars.count <= cLower.count else { return nil }

		if String(cLower) == String(qChars) {
			return 1000.0
		}

		if String(cLower).hasPrefix(String(qChars)) {
			let lengthPenalty = Double(cLower.count - qChars.count) * 0.6
			return max(620.0, 760.0 - lengthPenalty)
		}

		// Word-boundary / camelCase acronym match (e.g. "vsc" -> "Visual Studio Code", "rr" -> "RiffRaff")
		let initials = boundaryInitials(in: cChars, lowercased: cLower)
		if initials.count >= qChars.count && Array(initials.prefix(qChars.count)) == qChars {
			if initials.count == qChars.count {
				return max(610.0, 680.0 - Double(cChars.count) * 0.2)
			}
			let extraInitialsPenalty = Double(initials.count - qChars.count) * 8.0
			return max(520.0, 590.0 - extraInitialsPenalty)
		}

		if let range = candidate.range(of: trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive]) {
			let startOffset = candidate.distance(from: candidate.startIndex, to: range.lowerBound)
			let atBoundary = startOffset == 0 || isBoundary(at: startOffset, in: cChars)
			let boundaryBonus = atBoundary ? 110.0 : 0.0
			let positionPenalty = Double(startOffset) * 2.0
			let lengthPenalty = Double(cChars.count - qChars.count) * 0.5
			return max(300.0, 460.0 + boundaryBonus - positionPenalty - lengthPenalty)
		}

		var qIndex = 0
		var score = 200.0
		var previousMatchIndex: Int?

		for cIndex in 0..<cLower.count {
			if cLower[cIndex] == qChars[qIndex] {
				if isBoundary(at: cIndex, in: cChars) {
					score += 24.0
				}
				if let prev = previousMatchIndex {
					let gap = cIndex - prev - 1
					if gap == 0 {
						score += 18.0
					} else {
						score -= Double(gap) * 2.5
					}
				} else {
					score -= Double(cIndex) * 1.5
				}
				previousMatchIndex = cIndex
				qIndex += 1
				if qIndex == qChars.count {
					break
				}
			}
		}

		guard qIndex == qChars.count else { return nil }
		let lengthPenalty = Double(cChars.count - qChars.count) * 0.4
		return max(20.0, score - lengthPenalty)
	}

	private static func boundaryInitials(in chars: [Character], lowercased: [Character]) -> [Character] {
		var result: [Character] = []
		for index in 0..<chars.count where isBoundary(at: index, in: chars) {
			let ch = lowercased[index]
			if ch.isLetter || ch.isNumber {
				result.append(ch)
			}
		}
		return result
	}

	private static func isBoundary(at index: Int, in chars: [Character]) -> Bool {
		guard index > 0 else { return true }
		let prev = chars[index - 1]
		let curr = chars[index]
		if prev == " " || prev == "-" || prev == "_" || prev == "." || prev == "/" {
			return true
		}
		if prev.isLowercase && curr.isUppercase {
			return true
		}
		return false
	}
}
