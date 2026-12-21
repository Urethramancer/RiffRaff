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
		let cChars = Array(candidate)
		if candidateLower.hasPrefix(queryLower) {
			let lengthPenalty = Double(candidateLower.count - queryLower.count) * 0.6
			let endsAtBoundary = prefixEndsAtWordBoundary(queryLowerCount: queryLower.count, in: cChars, candidateLowerCount: candidateLower.count)
			let base = endsAtBoundary ? 930.0 : 900.0
			return max(750, base - lengthPenalty)
		}

		// Multi-word token matching (e.g. "act mon" -> "Activity Monitor", "store app" -> "App Store").
		if queryLower.contains(where: \.isWhitespace) {
			let tokens = queryLower.split(whereSeparator: \.isWhitespace).map(String.init)
			if tokens.count >= 2,
			   let tokenScore = scoreWordTokens(tokens, candidateChars: cChars, queryLength: queryLower.count) {
				return tokenScore
			}
		} else if candidateLower.contains(where: isSeparator) {
			// Joined-word matching (e.g. "appstore" -> "App Store", "diskutil" -> "Disk Utility").
			let joined = String(candidateLower.filter { !isSeparator($0) })
			if joined == queryLower {
				return 920.0
			}
			if queryLower.count >= 3, joined.hasPrefix(queryLower) {
				let lengthPenalty = Double(joined.count - queryLower.count) * 0.6
				return max(750.0, 860.0 - lengthPenalty)
			}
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
			return scoreSubstringMatch(range: range, candidate: candidate, cChars: cChars, queryLength: qChars.count)
		}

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
			return scoreSubstringMatch(range: range, candidate: candidate, cChars: cChars, queryLength: qChars.count)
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

	private static func isSeparator(_ ch: Character) -> Bool {
		ch == " " || ch == "-" || ch == "_" || ch == "." || ch == "/"
	}

	private static func isBoundary(at index: Int, in chars: [Character]) -> Bool {
		guard index > 0 else { return true }
		let prev = chars[index - 1]
		let curr = chars[index]
		if isSeparator(prev) {
			return true
		}
		if prev.isLowercase && curr.isUppercase {
			return true
		}
		return false
	}

	private static func prefixEndsAtWordBoundary(
		queryLowerCount: Int,
		in cChars: [Character],
		candidateLowerCount: Int
	) -> Bool {
		guard cChars.count == candidateLowerCount, queryLowerCount > 0, queryLowerCount < cChars.count else {
			return false
		}
		return isSeparator(cChars[queryLowerCount]) || isBoundary(at: queryLowerCount, in: cChars)
	}

	private static func scoreSubstringMatch(
		range: Range<String.Index>,
		candidate: String,
		cChars: [Character],
		queryLength: Int
	) -> Double {
		let startOffset = candidate.distance(from: candidate.startIndex, to: range.lowerBound)
		let endOffset = candidate.distance(from: candidate.startIndex, to: range.upperBound)
		let atStartBoundary = startOffset == 0 || isBoundary(at: startOffset, in: cChars)
		let atEndBoundary = endOffset == cChars.count
			|| (endOffset < cChars.count && (isSeparator(cChars[endOffset]) || isBoundary(at: endOffset, in: cChars)))

		if atStartBoundary && atEndBoundary && queryLength >= 3 {
			let positionPenalty = Double(startOffset) * 1.2
			let lengthPenalty = Double(max(0, cChars.count - queryLength)) * 0.4
			return max(750.0, 780.0 - positionPenalty - lengthPenalty)
		}

		let boundaryBonus = atStartBoundary ? 110.0 : 0.0
		let positionPenalty = Double(startOffset) * 2.0
		let lengthPenalty = Double(max(0, cChars.count - queryLength)) * 0.5
		return max(300.0, min(579.0, 460.0 + boundaryBonus - positionPenalty - lengthPenalty))
	}

	private static func extractWords(from chars: [Character]) -> [String] {
		var words: [String] = []
		var current = ""
		for index in chars.indices {
			let ch = chars[index]
			if isSeparator(ch) {
				if !current.isEmpty {
					words.append(current)
					current = ""
				}
				continue
			}
			if !current.isEmpty, index > 0, chars[index - 1].isLowercase && ch.isUppercase {
				words.append(current)
				current = ""
			}
			current.append(contentsOf: ch.lowercased())
		}
		if !current.isEmpty {
			words.append(current)
		}
		return words
	}

	private static func scoreWordTokens(
		_ tokens: [String],
		candidateChars: [Character],
		queryLength: Int
	) -> Double? {
		let words = extractWords(from: candidateChars)
		guard words.count >= tokens.count else { return nil }

		// First pass: in-order word-prefix match.
		var wordIndex = 0
		var exactWords = 0
		var skippedWords = 0
		var matchedAllInOrder = true
		for token in tokens {
			var found = false
			while wordIndex < words.count {
				let word = words[wordIndex]
				wordIndex += 1
				if word.hasPrefix(token) {
					if word == token { exactWords += 1 }
					found = true
					break
				}
				skippedWords += 1
			}
			if !found {
				matchedAllInOrder = false
				break
			}
		}

		let extraWords = words.count - tokens.count
		let lengthPenalty = Double(max(0, candidateChars.count - queryLength)) * 0.4
		if matchedAllInOrder {
			let raw = 840.0 + Double(exactWords) * 15.0 - Double(extraWords) * 10.0 - Double(skippedWords) * 8.0 - lengthPenalty
			return min(880.0, max(760.0, raw))
		}

		// Second pass: out-of-order word-prefix match (e.g. "store app" -> "App Store").
		var used = [Bool](repeating: false, count: words.count)
		var unorderedExact = 0
		for token in tokens {
			if let exactIdx = words.indices.first(where: { !used[$0] && words[$0] == token }) {
				used[exactIdx] = true
				unorderedExact += 1
			} else if let prefixIdx = words.indices.first(where: { !used[$0] && words[$0].hasPrefix(token) }) {
				used[prefixIdx] = true
			} else {
				return nil
			}
		}
		let raw = 780.0 + Double(unorderedExact) * 12.0 - Double(extraWords) * 10.0 - lengthPenalty
		return min(820.0, max(750.0, raw))
	}
}
