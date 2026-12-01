import Foundation

/// Fast subsequence and boundary-aware fuzzy matcher for launcher queries.
nonisolated struct FuzzyMatcher {
	/// Scores `candidate` against `query`, returning `nil` when `query` is not a subsequence.
	static func score(query: String, candidate: String) -> Double? {
		let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedQuery.isEmpty else { return nil }

		let queryLower = trimmedQuery.lowercased()
		let candidateLower = candidate.lowercased()
		if candidateLower == queryLower { return 1000 }
		if candidateLower.hasPrefix(queryLower) {
			let lengthPenalty = Double(candidateLower.count - queryLower.count) * 0.6
			return max(750, 900 - lengthPenalty)
		}

		let qChars = Array(queryLower)
		let cLower = Array(candidateLower)
		guard qChars.count <= cLower.count else { return nil }

		// Fast subsequence pre-check: avoids boundary/acronym work for non-matching candidates.
		var checkQ = 0
		for ch in cLower where ch == qChars[checkQ] {
			checkQ += 1
			if checkQ == qChars.count { break }
		}
		if checkQ < qChars.count {
			// Still allow diacritic-insensitive substring matches (e.g. "cafe" -> "Café").
			guard !candidate.utf8.allSatisfy({ $0 < 0x80 }) || !queryLower.utf8.allSatisfy({ $0 < 0x80 }),
				  let range = candidate.range(of: trimmedQuery, options: [.caseInsensitive, .diacriticInsensitive]) else {
				return nil
			}
			let cChars = Array(candidate)
			let startOffset = candidate.distance(from: candidate.startIndex, to: range.lowerBound)
			let atBoundary = startOffset == 0 || isBoundary(at: startOffset, in: cChars)
			let boundaryBonus = atBoundary ? 110.0 : 0.0
			let positionPenalty = Double(startOffset) * 2.0
			let lengthPenalty = Double(cChars.count - qChars.count) * 0.5
			return max(300.0, 460.0 + boundaryBonus - positionPenalty - lengthPenalty)
		}

		let cChars = Array(candidate)
		var isBoundaryAtLowerIndex = [Bool](repeating: false, count: cLower.count)
		var initials: [Character] = []
		var offset = 0
		let sameScalarLength = cChars.count == cLower.count
		for index in cChars.indices {
			if isBoundary(at: index, in: cChars), offset < cLower.count {
				isBoundaryAtLowerIndex[offset] = true
				let ch = cLower[offset]
				if ch.isLetter || ch.isNumber {
					initials.append(ch)
				}
			}
			offset += sameScalarLength ? 1 : cChars[index].lowercased().count
		}

		// Word-boundary / camelCase acronym match (e.g. "vsc" -> "Visual Studio Code", "rr" -> "RiffRaff")
		if initials.count >= qChars.count && Array(initials.prefix(qChars.count)) == qChars {
			if initials.count == qChars.count {
				return max(610.0, 680.0 - Double(cChars.count) * 0.2)
			}
			let extraInitialsPenalty = Double(initials.count - qChars.count) * 8.0
			return max(580.0, 600.0 - extraInitialsPenalty)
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
				if isBoundaryAtLowerIndex[cIndex] {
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
		return min(299.0, max(20.0, score - lengthPenalty))
	}

	static func matchClass(for score: Double) -> Int {
		if score == 1000 { return 3 }
		if score >= 750 { return 2 }
		return 1
	}

	static func isAcronym(_ score: Double) -> Bool {
		(580..<750).contains(score)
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
