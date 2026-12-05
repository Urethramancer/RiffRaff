import Foundation

/// Safe, crash-free recursive-descent arithmetic evaluator for inline launcher calculations.
nonisolated enum MathEvaluator {
	static func evaluate(
		_ input: String,
		locale: Locale = .current,
		allowBothDecimalSeparators: Bool = false
	) -> String? {
		var expr = input.trimmingCharacters(in: .whitespacesAndNewlines)
		if expr.hasPrefix("=") {
			expr = String(expr.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		if expr.hasSuffix("=") {
			expr = String(expr.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		guard !expr.isEmpty else { return nil }

		// Require at least one operator or function call so plain numbers don't trigger calculator mode
		let hasOperator = expr.contains(where: { "+-*/%^()".contains($0) })
			|| expr.localizedCaseInsensitiveContains("sqrt")
		guard hasOperator else { return nil }

		let decimalSeparator = locale.decimalSeparator?.first ?? "."
		var parser = Parser(
			expr,
			decimalSeparator: decimalSeparator,
			allowBothDecimalSeparators: allowBothDecimalSeparators
		)
		guard let value = parser.parseExpression(), parser.atEnd(), value.isFinite else {
			return nil
		}

		return formatNumber(value, locale: locale)
	}

	private static func formatNumber(_ value: Double, locale: Locale) -> String {
		if value.rounded(.towardZero) == value, abs(value) < Double(Int64.max / 2) {
			return String(Int64(value))
		}
		let formatter = NumberFormatter()
		formatter.locale = locale
		formatter.numberStyle = .decimal
		formatter.usesGroupingSeparator = false
		formatter.maximumFractionDigits = 8
		formatter.minimumFractionDigits = 0
		return formatter.string(from: NSNumber(value: value)) ?? String(value)
	}

	private struct Parser {
		private let chars: [Character]
		private let decimalSeparator: Character
		private let allowBothDecimalSeparators: Bool
		private var index: Int = 0

		init(_ input: String, decimalSeparator: Character, allowBothDecimalSeparators: Bool) {
			self.chars = Array(input)
			self.decimalSeparator = decimalSeparator
			self.allowBothDecimalSeparators = allowBothDecimalSeparators
		}

		mutating func atEnd() -> Bool {
			skipWhitespace()
			return index >= chars.count
		}

		private mutating func skipWhitespace() {
			while index < chars.count, chars[index].isWhitespace {
				index += 1
			}
		}

		private mutating func peek() -> Character? {
			skipWhitespace()
			return index < chars.count ? chars[index] : nil
		}

		mutating func parseExpression() -> Double? {
			guard var lhs = parseTerm() else { return nil }
			while let op = peek(), op == "+" || op == "-" {
				index += 1
				guard let rhs = parseTerm() else { return nil }
				lhs = (op == "+") ? (lhs + rhs) : (lhs - rhs)
			}
			return lhs
		}

		private mutating func parseTerm() -> Double? {
			guard var lhs = parsePower() else { return nil }
			while let op = peek(), op == "*" || op == "/" || op == "%" {
				index += 1
				guard let rhs = parsePower() else { return nil }
				switch op {
				case "*": lhs *= rhs
				case "/":
					guard rhs != 0 else { return nil }
					lhs /= rhs
				case "%":
					guard rhs != 0 else { return nil }
					lhs = lhs.truncatingRemainder(dividingBy: rhs)
				default: break
				}
			}
			return lhs
		}

		private mutating func parsePower() -> Double? {
			guard let base = parseUnary() else { return nil }
			if peek() == "^" {
				index += 1
				guard let exponent = parsePower() else { return nil }
				return pow(base, exponent)
			}
			return base
		}

		private mutating func parseUnary() -> Double? {
			if let ch = peek(), ch == "+" || ch == "-" {
				index += 1
				guard let val = parseUnary() else { return nil }
				return ch == "-" ? -val : val
			}
			return parsePrimary()
		}

		private mutating func parsePrimary() -> Double? {
			guard let ch = peek() else { return nil }

			if ch == "(" {
				index += 1
				guard let inner = parseExpression(), peek() == ")" else { return nil }
				index += 1
				return inner
			}

			if isNumberStart(ch) {
				return parseNumber()
			}

			if ch.isLetter {
				let start = index
				while index < chars.count, chars[index].isLetter {
					index += 1
				}
				let ident = String(chars[start..<index]).lowercased()
				switch ident {
				case "pi": return Double.pi
				case "e": return M_E
				case "sqrt":
					guard peek() == "(" else { return nil }
					index += 1
					guard let arg = parseExpression(), peek() == ")", arg >= 0 else { return nil }
					index += 1
					return sqrt(arg)
				default:
					return nil
				}
			}

			return nil
		}

		private func isNumberStart(_ ch: Character) -> Bool {
			if ch.isNumber { return true }
			if allowBothDecimalSeparators { return ch == "." || ch == "," }
			return ch == decimalSeparator
		}

		private func isGroupingSpace(_ ch: Character) -> Bool {
			ch == " " || ch == "\u{00A0}" || ch == "\u{202F}"
		}

		private func hasSpaceThousandsGroup(at pos: Int) -> Bool {
			guard pos + 3 < chars.count, isGroupingSpace(chars[pos]) else { return false }
			guard chars[pos + 1].isNumber, chars[pos + 2].isNumber, chars[pos + 3].isNumber else { return false }
			if pos + 4 < chars.count, chars[pos + 4].isNumber { return false }
			return true
		}

		private mutating func parseNumber() -> Double? {
			if !allowBothDecimalSeparators {
				var buffer: [Character] = []
				var seenSeparator = false
				var hasDigit = false
				var leadingDigits = 0
				var usedSpaceGrouping = false
				while index < chars.count {
					let c = chars[index]
					if c.isNumber {
						hasDigit = true
						if !seenSeparator && !usedSpaceGrouping { leadingDigits += 1 }
						buffer.append(c)
						index += 1
					} else if !seenSeparator,
							  (usedSpaceGrouping || (1...3).contains(leadingDigits)),
							  hasSpaceThousandsGroup(at: index) {
						usedSpaceGrouping = true
						hasDigit = true
						buffer.append(chars[index + 1])
						buffer.append(chars[index + 2])
						buffer.append(chars[index + 3])
						index += 4
					} else if c == decimalSeparator && !seenSeparator {
						seenSeparator = true
						buffer.append(".")
						index += 1
					} else {
						break
					}
				}
				guard hasDigit else { return nil }
				return Double(String(buffer))
			}

			var buffer: [Character] = []
			var seenPunctuation = false
			var leadingDigits = 0
			var usedSpaceGrouping = false
			while index < chars.count {
				let c = chars[index]
				if c.isNumber {
					if !seenPunctuation && !usedSpaceGrouping { leadingDigits += 1 }
					buffer.append(c)
					index += 1
				} else if !seenPunctuation,
						  (usedSpaceGrouping || (1...3).contains(leadingDigits)),
						  hasSpaceThousandsGroup(at: index) {
					usedSpaceGrouping = true
					buffer.append(chars[index + 1])
					buffer.append(chars[index + 2])
					buffer.append(chars[index + 3])
					index += 4
				} else if c == "." || c == "," {
					seenPunctuation = true
					buffer.append(c)
					index += 1
				} else {
					break
				}
			}
			return Self.parseFlexibleNumber(buffer[...])
		}

		private static func parseFlexibleNumber(_ slice: ArraySlice<Character>) -> Double? {
			guard slice.contains(where: \.isNumber) else { return nil }
			let dotPositions = slice.indices.filter { slice[$0] == "." }
			let commaPositions = slice.indices.filter { slice[$0] == "," }
			let totalSeparators = dotPositions.count + commaPositions.count

			if totalSeparators == 0 {
				return Double(String(slice))
			}

			if totalSeparators == 1 {
				let normalized = String(slice.map { $0 == "," ? "." : $0 })
				return Double(normalized)
			}

			if dotPositions.isEmpty || commaPositions.isEmpty {
				let separator: Character = dotPositions.isEmpty ? "," : "."
				let groups = slice.split(separator: separator, omittingEmptySubsequences: false)
				guard isValidThousandsGrouping(groups) else { return nil }
				let joined = groups.map { String($0) }.joined()
				return Double(joined)
			}

			guard let lastDot = dotPositions.last, let lastComma = commaPositions.last else { return nil }
			let decimalSep: Character = lastDot > lastComma ? "." : ","
			let groupSep: Character = decimalSep == "." ? "," : "."
			let decimalPositions = decimalSep == "." ? dotPositions : commaPositions
			let groupPositions = groupSep == "." ? dotPositions : commaPositions

			guard decimalPositions.count == 1,
				  let decimalIndex = decimalPositions.first,
				  let lastGroupIndex = groupPositions.last,
				  decimalIndex > lastGroupIndex else {
				return nil
			}

			let integerSlice = slice[..<decimalIndex]
			let fractionSlice = slice[slice.index(after: decimalIndex)...]
			guard !fractionSlice.isEmpty, fractionSlice.allSatisfy(\.isNumber) else { return nil }

			let groups = integerSlice.split(separator: groupSep, omittingEmptySubsequences: false)
			guard isValidThousandsGrouping(groups) else { return nil }

			let integerDigits = groups.map { String($0) }.joined()
			return Double("\(integerDigits).\(String(fractionSlice))")
		}

		private static func isValidThousandsGrouping(_ groups: [ArraySlice<Character>]) -> Bool {
			guard groups.count >= 2,
				  let first = groups.first,
				  (1...3).contains(first.count),
				  first.allSatisfy(\.isNumber) else {
				return false
			}
			return groups.dropFirst().allSatisfy { $0.count == 3 && $0.allSatisfy(\.isNumber) }
		}
	}
}
