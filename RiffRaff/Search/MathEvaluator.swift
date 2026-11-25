import Foundation

/// Safe, crash-free recursive-descent arithmetic evaluator for inline launcher calculations.
nonisolated enum MathEvaluator {
	static func evaluate(_ input: String) -> String? {
		var expr = input.trimmingCharacters(in: .whitespacesAndNewlines)
		if expr.hasPrefix("=") {
			expr = String(expr.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
		}
		guard !expr.isEmpty else { return nil }

		// Require at least one operator or function call so plain numbers don't trigger calculator mode
		let hasOperator = expr.contains(where: { "+-*/%^()".contains($0) })
			|| expr.localizedCaseInsensitiveContains("sqrt")
		guard hasOperator else { return nil }

		var parser = Parser(expr)
		guard let value = parser.parseExpression(), parser.atEnd(), value.isFinite else {
			return nil
		}

		// Avoid showing a result identical to a bare literal like "(5)"? Actually "(5)" -> "5" is fine.
		return formatNumber(value)
	}

	private static func formatNumber(_ value: Double) -> String {
		if value.rounded(.towardZero) == value, abs(value) < Double(Int64.max / 2) {
			return String(Int64(value))
		}
		let formatter = NumberFormatter()
		formatter.numberStyle = .decimal
		formatter.usesGroupingSeparator = false
		formatter.maximumFractionDigits = 8
		formatter.minimumFractionDigits = 0
		return formatter.string(from: NSNumber(value: value)) ?? String(value)
	}

	private struct Parser {
		private let chars: [Character]
		private var index: Int = 0

		init(_ input: String) {
			self.chars = Array(input)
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

			if ch.isNumber || ch == "." {
				let start = index
				var seenDot = false
				while index < chars.count {
					let c = chars[index]
					if c.isNumber {
						index += 1
					} else if c == "." && !seenDot {
						seenDot = true
						index += 1
					} else {
						break
					}
				}
				return Double(String(chars[start..<index]))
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
	}
}
